import CryptoKit
import Foundation
import Network
import Security
import VibeHardwareCore

/// The ticket is only sent in a QR code or over an already authenticated link.
/// The service name is public. The key is never advertised through Bonjour.
struct Ticket: Codable, Equatable {
    static let serviceType = "_vibehardware._tcp"
    let id: UUID
    let key: Data
    let expires: Date?

    init(id: UUID, key: Data, expires: Date) {
        self.id = id
        self.key = key
        self.expires = expires
    }

    init(expires: Date?) {
        id = UUID()
        key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        self.expires = expires
    }

    var payload: String? {
        guard let expires, key.count == 32 else { return nil }
        return ["VH1", Self.serviceType, id.uuidString, String(Int(expires.timeIntervalSince1970)), key.base64EncodedString()].joined(separator: "|")
    }

    init?(payload: String) {
        guard payload.utf8.count <= 160 else { return nil }
        let fields = payload.components(separatedBy: "|")
        guard fields.count == 5, fields[0] == "VH1", fields[1] == Self.serviceType,
              let session = UUID(uuidString: fields[2]),
              let timestamp = Int(fields[3]),
              let secret = Data(base64Encoded: fields[4]), secret.count == 32
        else { return nil }
        let expiration = Date(timeIntervalSince1970: Double(timestamp))
        guard expiration > Date(), expiration.timeIntervalSinceNow <= 180 else { return nil }
        id = session
        expires = expiration
        key = secret
    }

    // Network.framework supports PSK with this TLS 1.2 suite. Require it on
    // both sides and check the negotiated suite before sending any message.
    static let suite = tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!

    var parameters: NWParameters {
        let identity = Data("VibeHardware-v1-\(id)".utf8)
        let psk = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), info: identity, outputByteCount: 32)
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, Self.suite)
        sec_protocol_options_add_pre_shared_key(
            options, psk.withUnsafeBytes { DispatchData(bytes: $0) } as __DispatchData,
            identity.withUnsafeBytes { DispatchData(bytes: $0) } as __DispatchData
        )
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let result = NWParameters(tls: tls, tcp: tcp)
        result.includePeerToPeer = true
        return result
    }
}

/// Signaling, sampled AR frames and review decisions use the paired link.
/// Microphone and speaker audio stay on the negotiated WebRTC connection.
public enum LiveRequest: Codable, Equatable, Sendable {
    case start(offer: String, revision: UInt64)
    case connected
    case sharing(Bool)
    case frame(jpeg: Data, revision: UInt64)
    case decide(proposal: UUID, apply: Bool)
    case end

    // A headset can negotiate voice and review edits, but never supply an AR feed.
    func isAllowed(vision: Bool) -> Bool {
        switch self {
        case .frame, .sharing: return !vision && isValid
        case .start, .connected, .decide, .end: return isValid
        }
    }

    public static let maxFrameBytes = 120 * 1024

    var isValid: Bool {
        switch self {
        case let .start(offer, _):
            return (1...65_536).contains(offer.utf8.count)
        case let .frame(jpeg, _):
            return jpeg.count <= Self.maxFrameBytes && jpeg.starts(with: [0xff, 0xd8, 0xff])
                && jpeg.suffix(2).elementsEqual([0xff, 0xd9])
        default: return true
        }
    }
}

public enum LiveResponse: Codable, Equatable, Sendable {
    case answer(String)
    case caption(String)
    case review(id: UUID, changes: [String])
    case reviewFinished(id: UUID, message: String)
    case notice(String)
    case ended(String?)

    // A circuit can move and rotate 8 parts plus 64 accessories, replace
    // both ends and routes of 64 jumpers, and change display and firmware.
    // This also covers the smaller panel diff (64 controls, 9 settings and
    // one connections summary). Either edit may remove and add model IDs.
    static let maxReviewChanges = 2 * (8 + 64) + 2 * 64 + 2 + 2 * 64

    var isValid: Bool {
        switch self {
        case let .answer(answer): return (1...65_536).contains(answer.utf8.count)
        case let .caption(text), let .notice(text), let .reviewFinished(_, text): return text.utf8.count <= 16_384
        case let .ended(reason): return (reason?.utf8.count ?? 0) <= 16_384
        case let .review(_, changes):
            return (1...Self.maxReviewChanges).contains(changes.count) && changes.allSatisfy { $0.utf8.count <= 66 * 1024 }
                && changes.reduce(0) { $0 + $1.utf8.count } <= 150 * 1024
        }
    }
}

public enum DesignAction: String, Codable, Sendable {
    case create, accept
}

public struct DesignStatus: Codable, Equatable, Sendable {
    public let id: UUID
    public let isDesigning: Bool
    public let hasPreview: Bool

    public init(id: UUID, isDesigning: Bool, hasPreview: Bool) {
        self.id = id
        self.isDesigning = isDesigning
        self.hasPreview = hasPreview
    }
}

enum Message: Codable {
    // Optional fields let older peers keep controlling the circuit. Only use
    // the design request/response messages after capability negotiation.
    case session(Ticket, live: Bool? = nil, designs: Bool? = nil)
    case input(pressed: Bool, revision: UInt64, sequence: UInt64, designID: UUID? = nil, controlID: String? = nil)
    case update(project: HardwareProject?, state: HardwareState, revision: UInt64, design: DesignStatus? = nil)
    case designRequest(UUID, action: DesignAction, designID: UUID, revision: UInt64)
    case designResult(UUID, error: String?)
    case liveRequest(UUID, LiveRequest)
    case liveResponse(UUID, LiveResponse)
    case frameReceived(UUID)
    case heartbeat
    case end

    static let standardLimit = 1_048_576
    // Base64-encoded USDZ data plus the document and simulation metadata.
    static let projectLimit = ((USDZModel.byteLimit + 2) / 3) * 4 + 2 * standardLimit

    var sizeLimit: Int {
        if case .update(.some, _, _, _) = self { return Self.projectLimit }
        return Self.standardLimit
    }

    func encodedBody() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let body = try encoder.encode(self)
        guard body.count <= sizeLimit else { throw ProjectIssue("The paired message exceeds its size limit.") }
        return body
    }
}

/// One bounded length-prefixed stream over the authenticated local connection.
@MainActor
final class Link {
    private let connection: NWConnection
    private var closed = false
    private var watchdog: Task<Void, Never>?
    private var lastReceived = ContinuousClock.now
    private var partialBody = Data()
    var receivesProjects = false
    var onReady: (() -> Void)?
    var onReceive: ((Message) -> Void)?
    var onLoss: (() -> Void)?

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                switch state {
                case .ready:
                    guard let metadata = self.connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
                          sec_protocol_metadata_get_negotiated_tls_ciphersuite(metadata.securityProtocolMetadata) == Ticket.suite
                    else { return self.close() }
                    self.lastReceived = .now
                    self.onReady?()
                    self.read(length: 4, header: true)
                case .failed, .cancelled, .waiting:
                    self.close()
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !self.closed else { return }
                guard self.lastReceived.duration(to: .now) < .seconds(10) else { return self.close() }
                if case .ready = self.connection.state { self.send(.heartbeat) }
            }
        }
    }

    func send(_ message: Message) {
        guard !closed else { return }
        guard let body = try? message.encodedBody() else { return close() }
        var length = UInt32(body.count).bigEndian
        var frame = withUnsafeBytes(of: &length) { Data($0) }
        frame.append(body)
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            MainActor.assumeIsolated {
                if error != nil { self?.close() }
            }
        })
    }

    private func read(length: Int, header: Bool) {
        guard !closed else { return }
        // Read large model transfers incrementally so activity keeps the watchdog alive.
        connection.receive(minimumIncompleteLength: min(length, 64 * 1024), maximumLength: length) { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                guard error == nil, let data, !data.isEmpty else { return self.close() }
                self.lastReceived = .now
                if header {
                    guard data.count == 4 else { return self.close() }
                    let size = data.reduce(0) { ($0 << 8) | Int($1) }
                    let limit = self.receivesProjects ? Message.projectLimit : Message.standardLimit
                    guard (1...limit).contains(size) else { return self.close() }
                    self.read(length: size, header: false)
                } else {
                    if data.count < length {
                        self.partialBody.append(data)
                        return self.read(length: length - data.count, header: false)
                    }
                    let body: Data
                    if self.partialBody.isEmpty {
                        body = data
                    } else {
                        self.partialBody.append(data)
                        body = self.partialBody
                        self.partialBody = Data()
                    }
                    guard let message = try? JSONDecoder().decode(Message.self, from: body),
                          body.count <= message.sizeLimit else { return self.close() }
                    if case .end = message {
                        self.onReceive?(message)
                        self.close()
                        return
                    }
                    self.onReceive?(message)
                    self.read(length: 4, header: true)
                }
            }
        }
    }

    func close(ending: Bool = false) {
        guard !closed else { return }
        if ending, case .ready = connection.state {
            send(.end)
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [connection] _ in
                connection.cancel()
            })
        } else {
            connection.cancel()
        }
        closed = true
        watchdog?.cancel()
        onLoss?()
    }

    deinit { if !closed { connection.cancel() } }
}
