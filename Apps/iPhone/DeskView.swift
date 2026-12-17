import ARKit
import RealityKit
import SwiftUI
import VibeHardwareConnection
import VibeHardwareCore
import VibeHardwareRenderer

enum TrackingStatus: String {
    case scanning = "Move slowly to find a flat surface."
    case ready = "Tap a desk to place your design."
    case placed = "Placed"
    case lost = "Tracking paused. Move slowly or choose Reposition."
}

struct DeskView: UIViewRepresentable {
    let project: HardwareProject
    let state: HardwareState
    @Binding var selection: String?
    @Binding var tracking: TrackingStatus
    let separation: Float
    let showLid: Bool
    let operate: Bool
    let reset: Int
    let press: (String, Bool) -> Void
    let captureID: UUID?
    let revision: UInt64?
    let sendFrame: (Data?, UUID, UInt64) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        context.coordinator.setup(view)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        let coordinator = context.coordinator
        let restart = coordinator.owner.reset != reset
        coordinator.owner = self
        if restart { coordinator.start() }
        coordinator.scene.update(project: project, state: state, selection: selection,
                                 separation: separation, showLid: showLid)
        // The product tray already sits at y = 0 even when the layers separate.
        coordinator.scene.root.position.y = project.product == nil ? 0.003 + separation * 0.007 : 0
    }

    static func dismantleUIView(_ view: ARView, coordinator: Coordinator) {
        coordinator.cancelSampling()
        view.session.delegate = nil
        view.session.pause()
        coordinator.release()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate, @preconcurrency ARSessionDelegate {
        var owner: DeskView
        let scene = CircuitScene()
        private weak var view: ARView?
        private var placement: AnchorEntity?
        private var pressing: String?
        private var initial: CGPoint?
        private var angle: Float = 0
        private var hasSurface = false
        private var nextSample = ContinuousClock.now
        private var sampling = false

        init(_ owner: DeskView) { self.owner = owner }

        func setup(_ view: ARView) {
            self.view = view
            view.session.delegateQueue = .main
            view.session.delegate = self
            let touch = UILongPressGestureRecognizer(target: self, action: #selector(interact))
            touch.minimumPressDuration = 0
            touch.delegate = self
            view.addGestureRecognizer(touch)
            view.addGestureRecognizer(UIRotationGestureRecognizer(target: self, action: #selector(rotate)))
            start()
        }

        func start() {
            release()
            placement?.removeFromParent()
            placement = nil
            angle = 0
            scene.root.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
            hasSurface = false
            let configuration = ARWorldTrackingConfiguration()
            configuration.planeDetection = [.horizontal]
            view?.session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
            Task { @MainActor in owner.tracking = .scanning }
        }

        func release() {
            if let id = pressing { owner.press(id, false) }
            pressing = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIRotationGestureRecognizer
        }

        @objc private func interact(_ gesture: UILongPressGestureRecognizer) {
            guard let view, case .normal = view.session.currentFrame?.camera.trackingState else { return release() }
            let point = gesture.location(in: view)
            switch gesture.state {
            case .began:
                initial = point
                if placement != nil, owner.operate, let id = scene.controlID(at: point, in: view) {
                    pressing = id
                    initial = nil
                    owner.press(id, true)
                }
            case .changed:
                if let id = pressing, scene.controlID(at: point, in: view) != id { release() }
            case .ended:
                defer { release(); initial = nil }
                guard let initial, hypot(point.x - initial.x, point.y - initial.y) < 12 else { return }
                if placement == nil {
                    guard let hit = view.raycast(from: point, allowing: .existingPlaneGeometry, alignment: .horizontal).first else { return }
                    let anchor = AnchorEntity(world: hit.worldTransform)
                    anchor.addChild(scene.root)
                    view.scene.addAnchor(anchor)
                    placement = anchor
                    owner.tracking = .placed
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                } else if !owner.operate || owner.project.product != nil {
                    owner.selection = scene.pick(at: point, in: view)
                }
            default: release()
            }
        }

        @objc private func rotate(_ gesture: UIRotationGestureRecognizer) {
            guard owner.tracking == .placed, gesture.state == .changed else { return }
            release()
            initial = nil
            angle -= Float(gesture.rotation)
            gesture.rotation = 0
            scene.root.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
        }

        func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
            guard anchors.contains(where: { ($0 as? ARPlaneAnchor)?.alignment == .horizontal }) else { return }
            hasSurface = true
            if let camera = session.currentFrame?.camera { updateTracking(camera) }
        }

        func cancelSampling() { placement = nil }

        // Capture only RealityKit's camera + virtual circuit, never the sheet,
        // device UI or QR scanner. Don't retain ARFrames or queue up encodes.
        func session(_ session: ARSession, didUpdate frame: ARFrame) {
            guard let capture = owner.captureID, let revision = owner.revision,
                  !sampling, ContinuousClock.now >= nextSample, let view, placement != nil,
                  owner.tracking == .placed, case .normal = frame.camera.trackingState else { return }
            sampling = true
            nextSample = .now + .seconds(3)
            let limit = LiveRequest.maxFrameBytes
            view.snapshot(saveToHDR: false) { [weak self] image in
                Task { @MainActor in
                    guard let self else { return }
                    defer { self.sampling = false }
                    let data = await Task.detached(priority: .utility) {
                        image.flatMap { Self.jpeg($0, limit: limit) }
                    }.value
                    guard self.owner.captureID == capture, self.owner.revision == revision,
                          self.owner.tracking == .placed, self.placement != nil else { return }
                    self.owner.sendFrame(data, capture, revision)
                }
            }
        }

        private nonisolated static func jpeg(_ image: UIImage, limit: Int) -> Data? {
            let longest = max(image.size.width, image.size.height)
            guard longest > 0 else { return nil }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            for edge: CGFloat in [640, 448, 288] {
                let ratio = min(1, edge / longest)
                let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
                let renderer = UIGraphicsImageRenderer(size: size, format: format)
                let data = renderer.jpegData(withCompressionQuality: 0.62) { _ in
                    image.draw(in: CGRect(origin: .zero, size: size))
                }
                if !data.isEmpty, data.count <= limit { return data }
            }
            return nil
        }

        func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
            updateTracking(camera)
        }

        private func updateTracking(_ camera: ARCamera) {
            if case .normal = camera.trackingState {
                owner.tracking = placement != nil ? .placed : (hasSurface ? .ready : .scanning)
            } else {
                release()
                owner.tracking = placement == nil ? .scanning : .lost
            }
        }

        func sessionWasInterrupted(_ session: ARSession) { release(); owner.tracking = .lost }
        func session(_ session: ARSession, didFailWithError error: Error) { release(); owner.tracking = .lost }
    }
}
