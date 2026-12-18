import ARKit
import RealityKit
import SwiftUI
import VibeHardwareRenderer

@MainActor @Observable
final class HandSession {
    let model = HandheldAssembly()
    var owner: UUID?
    var error: String?
    var pressed: String?
    var gripping = false
    var ready = false
    private var world: WorldTrackingProvider?

    func release() {
        model.release()
        pressed = nil
        gripping = false
    }

    func recenter() async throws {
        release()
        guard let head = try await world?.initialPose() else {
            error = "Couldn’t locate the headset. Try Hold again."
            return
        }
        let pose = Transform(matrix: head)
        model.root.position = pose.translation + pose.rotation.act([0, -0.14, -0.42])
        model.root.orientation = pose.rotation * simd_quatf(angle: .pi / 5, axis: [1,0,0])
        model.root.isEnabled = true
        ready = true
    }

    func track() async {
        let session = ARKitSession()
        let tracking = HandTrackingProvider()
        let world = WorldTrackingProvider()
        self.world = world
        defer {
            session.stop()
            self.world = nil
            ready = false
            release()
        }
        do {
            try await session.run([tracking, world])
            try Task.checkCancellation()
            try await recenter()
            guard ready else { return }
            for await update in tracking.anchorUpdates {
                if Task.isCancelled { break }
                let anchor = update.anchor
                let side: HandPose.Side = anchor.chirality == .left ? .left : .right
                model.update(side, pose: update.event == .removed ? nil : anchor.pose)
                if pressed != model.pressed { pressed = model.pressed }
                if gripping != (model.holder != nil) { gripping = model.holder != nil }
            }
            if !Task.isCancelled { error = "Hand tracking stopped. Try Hold again." }
        } catch {
            if !Task.isCancelled { self.error = "Check Hand Tracking in Settings. \(error.localizedDescription)" }
        }
    }
}

private extension HandAnchor {
    var pose: HandPose? {
        guard isTracked, let skeleton = handSkeleton else { return nil }
        func point(_ name: HandSkeleton.JointName) -> SIMD3<Float>? {
            let joint = skeleton.joint(name)
            guard joint.isTracked else { return nil }
            return Transform(matrix: originFromAnchorTransform * joint.anchorFromJointTransform).translation
        }
        guard let thumb = point(.thumbTip), let index = point(.indexFingerTip),
              let knuckle = point(.middleFingerKnuckle) else { return nil }
        return HandPose(wrist: originFromAnchorTransform, thumb: thumb, index: index, knuckle: knuckle,
                        middle: point(.middleFingerTip), ring: point(.ringFingerTip))
    }
}

struct HandSpace: View {
    let session: HandSession
    @Environment(\.scenePhase) private var phase

    var body: some View {
        RealityView { content in
            session.model.root.isEnabled = false
            content.add(session.model.root)
        }
        .task(id: phase) {
            if phase == .active { await session.track() }
            else { session.release() }
        }
        .onDisappear {
            session.release()
            session.owner = nil
        }
    }
}
