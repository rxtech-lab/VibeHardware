#if os(iOS) || os(visionOS)
import AVFAudio
#endif
import Foundation
#if os(visionOS)
@preconcurrency import LiveKitWebRTC
import OSLog

// LiveKit ships native visionOS slices and prefixes WebRTC symbols with LK.
typealias RTCAudioSession = LKRTCAudioSession
typealias RTCAudioSessionConfiguration = LKRTCAudioSessionConfiguration
typealias RTCAudioSessionDelegate = LKRTCAudioSessionDelegate
typealias RTCAudioTrack = LKRTCAudioTrack
typealias RTCConfiguration = LKRTCConfiguration
typealias RTCDataChannel = LKRTCDataChannel
typealias RTCDataChannelConfiguration = LKRTCDataChannelConfiguration
typealias RTCIceCandidate = LKRTCIceCandidate
typealias RTCIceConnectionState = LKRTCIceConnectionState
typealias RTCIceGatheringState = LKRTCIceGatheringState
typealias RTCMediaConstraints = LKRTCMediaConstraints
typealias RTCMediaStream = LKRTCMediaStream
typealias RTCPeerConnection = LKRTCPeerConnection
typealias RTCPeerConnectionDelegate = LKRTCPeerConnectionDelegate
typealias RTCPeerConnectionFactory = LKRTCPeerConnectionFactory
typealias RTCPeerConnectionState = LKRTCPeerConnectionState
typealias RTCSessionDescription = LKRTCSessionDescription
typealias RTCSignalingState = LKRTCSignalingState
#else
@preconcurrency import WebRTC
#endif

/// Runs on the device that owns the microphone. Only the Mac negotiates with
/// Codex. Realtime v3 closes the call on conversation.item.create, so shared
/// views go through the Mac's inspect_design tool, never this data channel.
@MainActor
final class LiveVoicePeer: NSObject {
    private static let ssl: Void = {
        #if os(visionOS)
        _ = LKRTCInitializeSSL()
        #else
        _ = RTCInitializeSSL()
        #endif
    }()

    private let factory: RTCPeerConnectionFactory
    #if os(iOS) || os(visionOS)
    private let audio = RTCAudioSession.sharedInstance()
    #endif
    private let onConnected: () -> Void
    private let onFailure: (String) -> Void

    private var connection: RTCPeerConnection?
    private var microphone: RTCAudioTrack?
    private var events: RTCDataChannel?
    private var disconnectTimeout: Task<Void, Never>?
    private var accepted = false
    private var connected = false
    private var closed = false
    #if os(visionOS)
    private static let log = Logger(subsystem: "com.rxlab.VibeHardwareMobile", category: "Voice")
    var onInitialTransportFailure: (() -> Void)?
    #endif

    init(onConnected: @escaping () -> Void, onFailure: @escaping (String) -> Void) {
        _ = Self.ssl
        #if os(iOS) || os(visionOS)
        // Disabling the track alone sends silence but can still open the mic.
        audio.useManualAudio = true
        audio.isAudioEnabled = false
        #endif
        factory = RTCPeerConnectionFactory()
        self.onConnected = onConnected
        self.onFailure = onFailure
        super.init()
        #if os(iOS) || os(visionOS)
        audio.add(self)
        #endif
    }

    func makeOffer() async throws -> String {
        guard !closed, connection == nil else { throw CancellationError() }
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        #if os(visionOS)
        // The local route to the paired Mac isn't necessarily the internet
        // route. Let ICE also try sockets routed by visionOS itself.
        configuration.enableIceGatheringOnAnyAddressPorts = true
        #endif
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
        #if os(visionOS)
        // A valid answer can still leave ICE checking a dead route until the
        // host times out. Give a fresh offer time to establish a new path.
        if connection.connectionState != .connected, disconnectTimeout == nil {
            disconnectTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard let self, !Task.isCancelled, !closed, !connected else { return }
                if self.connection?.connectionState == .connected { return notifyIfReady() }
                Self.log.error("WebRTC did not connect after applying the answer")
                transportFailed()
            }
        }
        #endif
        notifyIfReady()
    }

    private func notifyIfReady() {
        guard accepted, !connected, connection?.connectionState == .connected else { return }
        connected = true
        onConnected()
    }

    func setMuted(_ muted: Bool) {
        guard connected, !closed else { return }
        #if os(iOS) || os(visionOS)
        if !muted && !audio.isAudioEnabled {
            let config = RTCAudioSessionConfiguration.webRTC()
            config.category = AVAudioSession.Category.playAndRecord.rawValue
            config.mode = AVAudioSession.Mode.voiceChat.rawValue
            #if os(visionOS)
            config.categoryOptions = []
            // The current headset route may require its own channel count,
            // sample rate or buffer duration. Activation errors still matter.
            audio.ignoresPreferredAttributeConfigurationErrors = true
            #else
            config.categoryOptions = [.allowBluetoothHFP, .defaultToSpeaker]
            #endif
            RTCAudioSessionConfiguration.setWebRTC(config)
            // WebRTC owns balanced AVAudioSession activation and deactivation.
            audio.isAudioEnabled = true
        }
        #endif
        // After startup, muting must keep the reply audible.
        microphone?.isEnabled = !muted
    }

    #if os(macOS)
    /// Read both sides of the existing call without starting another microphone capture.
    func audioLevel() async -> Double {
        guard connected, !closed, let connection else { return 0 }
        let includeInput = microphone?.isEnabled == true
        let report = await connection.statistics()
        return report.statistics.values.compactMap { stat -> Double? in
            guard stat.type == "inbound-rtp" || (includeInput && stat.type == "media-source") else { return nil }
            return (stat.values["audioLevel"] as? NSNumber)?.doubleValue
        }.max() ?? 0
    }
    #endif

    func close() {
        guard !closed else { return }
        closed = true
        disconnectTimeout?.cancel()
        disconnectTimeout = nil
        microphone?.isEnabled = false
        #if os(iOS) || os(visionOS)
        audio.isAudioEnabled = false
        audio.remove(self)
        #endif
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

    private func transportFailed() {
        #if os(visionOS)
        if !connected, let onInitialTransportFailure {
            close()
            onInitialTransportFailure()
            return
        }
        #endif
        fail("The Codex audio connection ended. Try calling again.")
    }

    private struct CallError: LocalizedError {
        var errorDescription: String? { "Couldn’t prepare the Codex audio connection." }
    }
}

#if os(iOS) || os(visionOS)
extension LiveVoicePeer: RTCAudioSessionDelegate {
    nonisolated func audioSessionDidBeginInterruption(_ session: RTCAudioSession) {
        Task { @MainActor [weak self] in self?.fail("The audio session was interrupted. Start a new call to resume.") }
    }

    nonisolated func audioSession(_ session: RTCAudioSession, failedToSetActive active: Bool, error: Error) {
        guard active else { return }
        #if os(visionOS)
        let code = (error as NSError).code
        Task { @MainActor [weak self] in
            Self.log.error("Audio activation failed (\(code))")
            self?.fail("Vision Pro couldn’t activate call audio (\(code)). End any other audio call and try again.")
        }
        #else
        Task { @MainActor [weak self] in self?.fail("Couldn’t activate call audio.") }
        #endif
    }

    nonisolated func audioSession(_ session: RTCAudioSession, audioUnitStartFailedWithError error: Error) {
        #if os(visionOS)
        let code = (error as NSError).code
        Task { @MainActor [weak self] in
            Self.log.error("Audio unit startup failed (\(code))")
            self?.fail("Vision Pro couldn’t start the microphone and speaker (\(code)). Check your audio devices and try again.")
        }
        #else
        Task { @MainActor [weak self] in self?.fail("Couldn’t start call audio.") }
        #endif
    }

    nonisolated func audioSessionMediaServerTerminated(_ session: RTCAudioSession) {
        Task { @MainActor [weak self] in self?.fail("Call audio became unavailable. Try calling again.") }
    }
}
#endif

extension LiveVoicePeer: RTCPeerConnectionDelegate {
    nonisolated func peerConnection(_ peer: RTCPeerConnection, didChange state: RTCPeerConnectionState) {
        Task { @MainActor [weak self] in
            guard let self, !closed else { return }
            #if os(visionOS)
            Self.log.info("WebRTC state \(state.rawValue), answer applied \(self.accepted), previously connected \(self.connected)")
            #endif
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
                        self.transportFailed()
                    }
                }
            case .failed, .closed: transportFailed()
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
