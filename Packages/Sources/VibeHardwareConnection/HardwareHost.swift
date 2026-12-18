import Combine
import Foundation
import Network
import VibeHardwareCore

/// Owns a single, revocable device session. The host assigns device identity
/// and accepts only controls present in its current design.
@MainActor
public final class HardwareHost: ObservableObject {
    @Published public private(set) var qrPayload: String?
    @Published public private(set) var expiresAt: Date?
    @Published public private(set) var status = "Disconnected"
    @Published public private(set) var isConnected = false
    public var hasSession: Bool { session != nil }
    public var onControl: ((ControlEvent) -> Void)?
    public var onDisconnect: ((String) -> Void)?
    public var onLive: ((UUID, LiveRequest) -> Void)?
    public var onDesign: ((UUID, DesignAction) -> Void)?
    public private(set) var pendingDesign: UUID? {
        didSet { designTimeout?.cancel() }
    }
    private var designTimeout: Task<Void, Never>?

    private var listener: NWListener?
    private var pending: [ObjectIdentifier: Link] = [:]
    private var peer: Link?
    private var receivedLiveRequest = false
    private var timer: Task<Void, Never>?
    private var session: Ticket?
    private var lastSequence: UInt64 = 0
    private var snapshot: (project: HardwareProject, state: HardwareState, revision: UInt64, design: DesignStatus?)?
    private var sentRevision: UInt64?

    public init() {}

    public func publish(project: HardwareProject, state: HardwareState, revision: UInt64, design: DesignStatus? = nil) {
        // Saving or renaming a document doesn't change its simulator revision.
        if snapshot?.design?.id != design?.id || snapshot?.project.name != project.name { sentRevision = nil }
        snapshot = (project, state, revision, design)
        sync()
    }

    public func finishDesign(_ id: UUID, error: String? = nil) {
        guard pendingDesign == id else { return }
        pendingDesign = nil
        peer?.send(.designResult(id, error: error))
    }

    public func sendLive(_ message: LiveResponse, id: UUID) {
        guard isConnected, receivedLiveRequest, message.isValid else { return }
        peer?.send(.liveResponse(id, message))
    }

    private func sync() {
        guard let peer, let snapshot else { return }
        peer.send(.update(project: sentRevision == snapshot.revision ? nil : snapshot.project,
                          state: snapshot.state, revision: snapshot.revision, design: snapshot.design))
        sentRevision = snapshot.revision
    }

    @Published public private(set) var vision = false

    public func start() {
        start(Ticket(expires: Date().addingTimeInterval(120)), vision: false)
    }

    func start(_ invitation: Ticket, vision: Bool) {
        stop()
        self.vision = vision
        status = "Preparing pairing code…"
        listen(using: invitation)
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled, let self, self.session == nil else { return }
            self.stop()
            self.status = "Code expired. Generate a new code to pair."
        }
    }

    public func stop() {
        timer?.cancel()
        pendingDesign = nil
        endListening()
        let old = peer
        peer = nil
        old?.close(ending: true)
        if let session, isConnected { onDisconnect?(session.id.uuidString) }
        session = nil
        lastSequence = 0
        isConnected = false
        qrPayload = nil
        expiresAt = nil
        status = "Disconnected"
        vision = false
    }

    private func listen(using ticket: Ticket) {
        do {
            let server = try NWListener(using: ticket.parameters)
            server.service = NWListener.Service(name: ticket.id.uuidString, type: Ticket.serviceType)
            listener = server
            server.stateUpdateHandler = { [weak self, weak server] state in
                MainActor.assumeIsolated {
                    guard let self, let server, self.listener === server else { return }
                    switch state {
                    case .ready:
                        if let expiration = ticket.expires {
                            self.expiresAt = expiration
                            if !self.vision { self.qrPayload = ticket.payload }
                            self.status = self.vision ? "Connecting to Vision Pro…" : "Scan with VibeHardware on iPhone"
                        }
                    case .failed:
                        self.stop()
                        self.status = "Cannot listen. Allow local network access in System Settings and try again."
                    case .waiting:
                        self.status = "Waiting for local network access…"
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self, weak server] incoming in
                MainActor.assumeIsolated {
                    guard let self, let server, self.listener === server, self.pending.count < 4 else {
                        incoming.cancel()
                        return
                    }
                    self.accept(incoming, ticket: ticket)
                }
            }
            server.start(queue: .main)
        } catch {
            stop()
            status = "Unable to start pairing. \(error.localizedDescription)"
        }
    }

    private func endListening() {
        listener?.cancel()
        listener = nil
        let waiting = pending.values
        pending.removeAll()
        for link in waiting { link.close() }
    }

    private func accept(_ incoming: NWConnection, ticket: Ticket) {
        let link = Link(incoming)
        let id = ObjectIdentifier(link)
        pending[id] = link
        link.onLoss = { [weak self] in self?.pending[id] = nil }
        link.onReady = { [weak self, weak link] in
            guard let self, let link, self.pending[id] != nil else { return }
            if let deadline = ticket.expires {
                guard deadline > Date(), self.session == nil else { return link.close() }
                self.session = Ticket(expires: nil)
            }
            guard let credential = self.session else { return link.close() }
            self.pending[id] = nil
            self.endListening()
            self.timer?.cancel()
            self.expiresAt = nil
            self.qrPayload = nil
            self.peer = link
            self.receivedLiveRequest = false
            self.sentRevision = nil
            self.isConnected = true
            self.status = self.vision ? "Vision Pro connected" : "iPhone connected"
            link.onLoss = { [weak self, weak link] in
                guard let self, let link, self.peer === link else { return }
                self.peer = nil
                self.pendingDesign = nil
                self.isConnected = false
                self.status = "Reconnecting…"
                self.onDisconnect?(credential.id.uuidString)
                if self.session == credential { self.listen(using: credential) }
            }
            let supportsLive = self.onLive != nil
            let supportsDesigns = !self.vision && self.onDesign != nil && self.snapshot?.design != nil
            link.onReceive = { [weak self, weak link] message in
                guard let self, let link, self.peer === link else { return }
                switch message {
                case let .designRequest(id, action, designID, revision):
                    guard supportsDesigns, let handle = self.onDesign else { return link.close() }
                    guard self.pendingDesign == nil, self.snapshot?.design?.id == designID,
                          revision == self.snapshot?.revision else {
                        link.send(.designResult(id, error: "The design changed. Try again."))
                        return
                    }
                    self.pendingDesign = id
                    // Opening a document is asynchronous. If the window never
                    // appears, allow a retry before the iPhone's 15s deadline.
                    self.designTimeout = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(12))
                        guard !Task.isCancelled else { return }
                        self?.finishDesign(id, error: "The Mac couldn’t open the design in time. Try again.")
                    }
                    handle(id, action)
                case let .liveRequest(id, request):
                    guard supportsLive, request.isAllowed(vision: self.vision) else { return link.close() }
                    self.receivedLiveRequest = true
                    if case .frame = request { link.send(.frameReceived(id)) }
                    self.onLive?(id, request)
                case let .input(pressed, revision, sequence, designID, controlID):
                    guard sequence > self.lastSequence, revision == self.snapshot?.revision,
                          designID == nil || designID == self.snapshot?.design?.id else {
                        self.sentRevision = nil
                        self.sync()
                        return
                    }
                    let control = controlID ?? "button"
                    if let panel = self.snapshot?.project.product {
                        guard panel.features.contains(where: { $0.kind == .key && "cap_" + $0.id == control }) else { return }
                    } else if control != "button" { return }
                    self.lastSequence = sequence
                    self.onControl?(ControlEvent(deviceID: credential.id.uuidString, controlID: control, pressed: pressed,
                                                 projectRevision: revision, inputSequence: sequence))
                case .end: self.stop()
                case .heartbeat: break
                default: self.peer?.close()
                }
            }
            link.send(.session(credential, live: supportsLive ? true : nil, designs: supportsDesigns ? true : nil))
            self.sync()
        }
        link.start()
    }

    deinit { listener?.cancel() }
}
