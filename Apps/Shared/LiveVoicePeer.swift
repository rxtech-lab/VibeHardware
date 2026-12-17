#if os(iOS)
import AVFAudio
#endif
import Foundation
@preconcurrency import WebRTC

/// Runs on the device that owns the microphone. Only the Mac negotiates with
/// Codex. Audio and optional rendered views share the resulting WebRTC session.
@MainActor
final class LiveVoicePeer: NSObject {
    // Leave room for the base64 envelope under the default 64 KiB SCTP limit.
    static let maxImageBytes = 47_000
    private static let ssl: Void = { _ = RTCInitializeSSL() }()

    private let factory: RTCPeerConnectionFactory
    #if os(iOS)
    private let audio = RTCAudioSession.sharedInstance()
    #endif
    private let onConnected: () -> Void
    private let onFailure: (String) -> Void
    var onImageError: ((String) -> Void)?

    private var connection: RTCPeerConnection?
    private var microphone: RTCAudioTrack?
    private var events: RTCDataChannel?
    private var disconnectTimeout: Task<Void, Never>?
    private var accepted = false
    private var connected = false
    private var closed = false
    private var imagesRejected = false

    init(onConnected: @escaping () -> Void, onFailure: @escaping (String) -> Void) {
        _ = Self.ssl
        #if os(iOS)
        // Disabling the track alone sends silence but can still open the mic.
        audio.useManualAudio = true
        audio.isAudioEnabled = false
        #endif
        factory = RTCPeerConnectionFactory()
        self.onConnected = onConnected
        self.onFailure = onFailure
        super.init()
        #if os(iOS)
        audio.add(self)
        #endif
    }

    func makeOffer() async throws -> String {
        guard !closed, connection == nil else { throw CancellationError() }
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let peer = factory.peerConnection(with: configuration, constraints: constraints, delegate: self)
        else { throw CallError() }
        connection = peer
        let track = factory.audioTrack(with: factory.audioSource(with: constraints), trackId: "microphone")
        track.isEnabled = false
        microphone = track
        guard peer.add(track, streamIds: ["voice"]) != nil,
              let channel = peer.dataChannel(forLabel: "oai-events", configuration: RTCDataChannelConfiguration())
        else { throw CallError() }
        events = channel
        channel.delegate = self

        let offer: RTCSessionDescription = try await withCheckedThrowingContinuation { continuation in
            peer.offer(for: constraints) { @Sendable description, error in
                if let description { continuation.resume(returning: description) }
                else { continuation.resume(throwing: error ?? CallError()) }
            }
        }
        guard !closed, !Task.isCancelled else { throw CancellationError() }
        try await peer.setLocalDescription(offer)
        // Codex accepts a single SDP offer and no trickled candidates.
        let deadline = ContinuousClock.now + .seconds(3)
        while !closed, peer.iceGatheringState != .complete, .now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard !closed, !Task.isCancelled else { throw CancellationError() }
        guard let sdp = peer.localDescription?.sdp else { throw CallError() }
        return sdp
    }

    func accept(answer: String) async throws {
        guard let connection, !accepted else { throw CancellationError() }
        try await connection.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: answer))
        guard !closed, !Task.isCancelled else { throw CancellationError() }
        accepted = true
        notifyIfReady()
    }

    private func notifyIfReady() {
        guard accepted, !connected, connection?.connectionState == .connected else { return }
        connected = true
        onConnected()
    }

    func setMuted(_ muted: Bool) {
        guard connected, !closed else { return }
        #if os(iOS)
        if !muted && !audio.isAudioEnabled {
            let config = RTCAudioSessionConfiguration.webRTC()
            config.category = AVAudioSession.Category.playAndRecord.rawValue
            config.mode = AVAudioSession.Mode.voiceChat.rawValue
            config.categoryOptions = [.allowBluetoothHFP, .defaultToSpeaker]
            RTCAudioSessionConfiguration.setWebRTC(config)
            // WebRTC owns balanced AVAudioSession activation and deactivation.
            audio.isAudioEnabled = true
        }
        #endif
        // After startup, muting must keep the reply audible.
        microphone?.isEnabled = !muted
    }

    /// Drop a frame rather than buffer stale views when the link is slow.
    func sendImage(_ jpeg: Data) -> Bool {
        guard connected, !closed, !imagesRejected, !jpeg.isEmpty, jpeg.count <= Self.maxImageBytes,
              let events else { return false }
        // The data channel can close while voice continues. Notify only on a
        // sharing attempt, so a voice-only call never gets an image warning.
        switch events.readyState {
        case .closing, .closed:
            disableImages("The Codex voice image channel closed.")
            return false
        case .open where events.bufferedAmount == 0: break
        default: return false
        }
        let message: [String: Any] = [
            "type": "conversation.item.create",
            "event_id": "ar-" + UUID().uuidString,
            "item": [
                "type": "message", "role": "user",
                "content": [["type": "input_image", "image_url": "data:image/jpeg;base64," + jpeg.base64EncodedString()]]
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes)
        else { return false }
        return events.sendData(RTCDataBuffer(data: data, isBinary: false))
    }

    private func disableImages(_ message: String) {
        guard !closed, !imagesRejected else { return }
        imagesRejected = true
        onImageError?(message)
    }

    func close() {
        guard !closed else { return }
        closed = true
        disconnectTimeout?.cancel()
        disconnectTimeout = nil
        microphone?.isEnabled = false
        #if os(iOS)
        audio.isAudioEnabled = false
        audio.remove(self)
        #endif
        events?.delegate = nil
        events?.close()
        events = nil
        connection?.delegate = nil
        connection?.close()
        connection = nil
        microphone = nil
    }

    private func fail(_ message: String) {
        guard !closed else { return }
        close()
        onFailure(message)
    }

    private struct CallError: LocalizedError {
        var errorDescription: String? { "Couldn’t prepare the Codex audio connection." }
    }
}

#if os(iOS)
extension LiveVoicePeer: RTCAudioSessionDelegate {
    nonisolated func audioSessionDidBeginInterruption(_ session: RTCAudioSession) {
        Task { @MainActor [weak self] in self?.fail("The audio session was interrupted. Start a new call to resume.") }
    }

    nonisolated func audioSession(_ session: RTCAudioSession, failedToSetActive active: Bool, error: Error) {
        guard active else { return }
        Task { @MainActor [weak self] in self?.fail("Couldn’t activate iPhone call audio.") }
    }

    nonisolated func audioSession(_ session: RTCAudioSession, audioUnitStartFailedWithError error: Error) {
        Task { @MainActor [weak self] in self?.fail("Couldn’t start iPhone call audio.") }
    }

    nonisolated func audioSessionMediaServerTerminated(_ session: RTCAudioSession) {
        Task { @MainActor [weak self] in self?.fail("iPhone audio became unavailable. Try calling again.") }
    }
}
#endif

extension LiveVoicePeer: RTCDataChannelDelegate {
    nonisolated func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {}

    nonisolated func dataChannel(_ channel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard !buffer.isBinary, buffer.data.count < 65_536,
              let event = try? JSONSerialization.jsonObject(with: buffer.data) as? [String: Any],
              event["type"] as? String == "error", let error = event["error"] as? [String: Any] else { return }
        let id = error["event_id"] as? String ?? ""
        let detail = (error["message"] as? String ?? "").lowercased()
        guard id.hasPrefix("ar-") || detail.contains("image") || detail.contains("conversation.item.create")
        else { return }
        Task { @MainActor [weak self] in
            self?.disableImages("This Codex voice session declined image input.")
        }
    }
}

extension LiveVoicePeer: RTCPeerConnectionDelegate {
    nonisolated func peerConnection(_ peer: RTCPeerConnection, didChange state: RTCPeerConnectionState) {
        Task { @MainActor [weak self] in
            guard let self, !closed else { return }
            switch state {
            case .connected:
                disconnectTimeout?.cancel()
                disconnectTimeout = nil
                notifyIfReady()
            case .disconnected:
                // ICE may recover on its own during a brief network change.
                guard disconnectTimeout == nil else { return }
                disconnectTimeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    guard let self, !Task.isCancelled, !self.closed else { return }
                    self.disconnectTimeout = nil
                    if self.connection?.connectionState != .connected {
                        self.fail("The Codex audio connection ended. Try calling again.")
                    }
                }
            case .failed, .closed: fail("The Codex audio connection ended. Try calling again.")
            default: break
            }
        }
    }

    nonisolated func peerConnection(_ peer: RTCPeerConnection, didChange state: RTCSignalingState) {}
    nonisolated func peerConnection(_ peer: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peer: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ peer: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peer: RTCPeerConnection, didChange state: RTCIceConnectionState) {}
    nonisolated func peerConnection(_ peer: RTCPeerConnection, didChange state: RTCIceGatheringState) {}
    nonisolated func peerConnection(_ peer: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    nonisolated func peerConnection(_ peer: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ peer: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
