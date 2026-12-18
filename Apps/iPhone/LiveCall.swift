import AVFAudio
import Combine
import Foundation
import VibeHardwareConnection

/// One voice session can end without unpairing the simulator. Both asynchronous
/// peer callbacks and messages from the Mac must belong to the current call.
@MainActor
final class LiveCall: ObservableObject {
    enum Phase { case idle, connecting, active }
    struct Review: Identifiable {
        let id: UUID
        let changes: [String]
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var muted = false
    @Published private(set) var captureID: UUID?
    @Published private(set) var caption = ""
    @Published private(set) var review: Review?
    @Published private(set) var deciding = false
    @Published private(set) var notice: String?
    @Published private(set) var error: String?
    @Published private(set) var needsMicrophone = false

    // Audio session configuration is shared across all windows on the device.
    private static weak var owner: LiveCall?
    private weak var client: HardwareClient?
    private var id: UUID?
    private var peer: LiveVoicePeer?
    private var negotiation: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var dismissNotice: Task<Void, Never>?
    private var awaitingAnswer = false

    func start(on client: HardwareClient) {
        guard phase == .idle, client.connected, client.supportsLive else { return }
        guard Self.owner == nil else {
            error = "End the Codex call in your other window first."
            return
        }
        Self.owner = self
        phase = .connecting
        needsMicrophone = false
        error = nil
        notice = nil
        self.client = client
        client.onLive = { [weak self] incoming, response in
            guard let self, self.id == incoming else { return }
            self.receive(response, call: incoming)
        }
        beginAttempt(on: client, retrying: false)
    }

    private func beginAttempt(on client: HardwareClient, retrying: Bool) {
        let call = UUID()
        id = call
        negotiation = Task { [weak self] in
            let granted = await AVAudioApplication.requestRecordPermission()
            guard let self, id == call, !Task.isCancelled else { return }
            guard granted else {
                needsMicrophone = true
                return end("Allow microphone access in Settings to talk to Codex.")
            }
            guard client.connected else { return end("Your Mac disconnected.") }
            timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(45))
                guard !Task.isCancelled, self?.id == call else { return }
                self?.end("The call timed out. Check your connection and Codex on the Mac.")
            }
            let peer = LiveVoicePeer { [weak self] in
                guard let self, id == call, client.connected else { return }
                timeout?.cancel()
                phase = .active
                self.peer?.setMuted(false)
                client.sendLive(.connected, id: call)
            } onFailure: { [weak self] message in
                if self?.id == call { self?.end(message) }
            }
            #if os(visionOS)
            peer.onInitialTransportFailure = { [weak self] in
                guard let self, id == call, phase == .connecting else { return }
                guard client.connected, client.supportsLive else { return end("Your Mac disconnected.") }
                guard !retrying else {
                    return end("Vision Pro couldn’t reach Codex for audio. Check the headset’s internet connection and try again.")
                }
                // Retire the old ID before sending the new offer. Late answers
                // and end messages must never affect the replacement call.
                id = nil
                timeout?.cancel()
                negotiation?.cancel()
                awaitingAnswer = false
                self.peer = nil
                client.sendLive(.end, id: call)
                beginAttempt(on: client, retrying: true)
            }
            #endif
            self.peer = peer
            do {
                let offer = try await peer.makeOffer()
                guard id == call else { return }
                guard client.connected, let revision = client.snapshot?.revision,
                      (1...65_536).contains(offer.utf8.count) else { return end("Unable to start the call.") }
                awaitingAnswer = true
                client.sendLive(.start(offer: offer, revision: revision), id: call)
            } catch {
                if id == call { end("Couldn’t start call audio. Try calling again.") }
            }
        }
    }

    private func receive(_ response: LiveResponse, call: UUID) {
        switch response {
        case let .answer(answer):
            guard awaitingAnswer, let peer else { return }
            awaitingAnswer = false
            negotiation = Task { [weak self] in
                do { try await peer.accept(answer: answer) }
                catch {
                    if self?.id == call { self?.end("Couldn’t connect to Codex audio. Try calling again.") }
                }
            }
        case let .caption(text):
            caption = text
        case let .notice(message):
            flash(message)
        case let .review(proposal, changes):
            guard phase == .active, review == nil, !changes.isEmpty else { return }
            review = Review(id: proposal, changes: changes)
        case let .reviewFinished(proposal, message):
            guard proposal == review?.id else { return }
            deciding = false
            review = nil
            flash(message)
        case let .ended(reason):
            end(reason, notify: false)
        }
    }

    func toggleMute() {
        guard phase == .active else { return }
        muted.toggle()
        peer?.setMuted(muted)
    }

    func setSharing(_ enabled: Bool) {
        guard let id, phase == .active, enabled != (captureID != nil) else { return }
        captureID = enabled ? UUID() : nil
        client?.sendLive(.sharing(enabled), id: id)
    }

    func stopSharing(_ reason: String) {
        guard captureID != nil else { return }
        setSharing(false)
        flash(reason)
    }

    func sendFrame(_ data: Data?, capture: UUID, revision: UInt64) {
        guard captureID == capture, let id, let client, client.connected,
              client.snapshot?.revision == revision else { return }
        guard let data else { return stopSharing("Couldn’t capture the AR view. Sharing stopped.") }
        client.sendLive(.frame(jpeg: data, revision: revision), id: id)
    }

    func decide(_ apply: Bool, for proposal: UUID) {
        guard let review, review.id == proposal, let id, !deciding else { return }
        deciding = true
        client?.sendLive(.decide(proposal: review.id, apply: apply), id: id)
    }

    func clearError() {
        error = nil
        needsMicrophone = false
    }

    func end(_ reason: String? = nil, notify: Bool = true) {
        guard let id else { return }
        self.id = nil
        negotiation?.cancel()
        negotiation = nil
        timeout?.cancel()
        dismissNotice?.cancel()
        awaitingAnswer = false
        peer?.close()
        peer = nil
        if Self.owner === self { Self.owner = nil }
        if notify { client?.sendLive(.end, id: id) }
        client?.onLive = nil
        client = nil
        captureID = nil
        phase = .idle
        muted = false
        review = nil
        deciding = false
        caption = ""
        notice = nil
        error = reason
    }

    private func flash(_ message: String) {
        dismissNotice?.cancel()
        notice = message
        dismissNotice = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.notice = nil }
        }
    }
}
