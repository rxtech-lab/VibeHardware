import Combine
import Foundation
import Network
import VibeHardwareCore

@MainActor
public final class HardwareClient: ObservableObject {
    public struct Snapshot: Equatable {
        public let project: HardwareProject
        public let state: HardwareState
        public let revision: UInt64
        public let designID: UUID?
        public let isDesigning: Bool
        public let hasPreview: Bool
    }

    @Published public private(set) var snapshot: Snapshot?
    @Published public private(set) var connected = false
    @Published public private(set) var supportsLive = false
    @Published public private(set) var supportsDesigns = false
    @Published public private(set) var status = "Disconnected"
    @Published public private(set) var error: String?
    public var onLive: ((UUID, LiveResponse) -> Void)?
    private var browser: NWBrowser?
    private var peer: Link?
    private var liveCall: UUID?
    private var frameInFlight: UUID?
    private var timeout: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var credential: Ticket?
    private var sequence: UInt64 = 0
    private var heldControl: String?
    private var released = Set<String>()
    private var deadline = ContinuousClock.now
    private var paused = false
    private var designRequest: (id: UUID, reply: CheckedContinuation<Void, Error>, timer: Task<Void, Never>)?

    public init() {}

    public func createDesign() async throws { try await request(.create) }
    public func acceptDesign() async throws { try await request(.accept) }

    private func request(_ action: DesignAction) async throws {
        try Task.checkCancellation()
        guard connected, supportsDesigns, let peer, let snapshot, let designID = snapshot.designID else {
            throw ProjectIssue("Connect to a Mac with the latest VibeHardware to start designing.")
        }
        guard designRequest == nil else { throw ProjectIssue("Another design request is in progress.") }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { reply in
                let timer = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(15))
                    guard !Task.isCancelled else { return }
                    self?.complete(id, error: ProjectIssue("The Mac didn’t respond. Check the design on your Mac."))
                }
                designRequest = (id, reply, timer)
                peer.send(.designRequest(id, action: action, designID: designID, revision: snapshot.revision))
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.complete(id, error: CancellationError()) }
        }
    }

    private func complete(_ id: UUID, error: Error?) {
        guard let pending = designRequest, pending.id == id else { return }
        designRequest = nil
        pending.timer.cancel()
        if let error { pending.reply.resume(throwing: error) }
        else { pending.reply.resume() }
    }

    public func pair(_ payload: String) {
        disconnect()
        guard let invitation = Ticket(payload: payload) else {
            error = "This code is invalid or expired. Generate a new code in VibeHardware on your Mac."
            return
        }
        deadline = .now + .seconds(35)
        discover(invitation)
    }

    public func press(_ down: Bool, controlID: String = "button") {
        guard connected, let snapshot else { return }
        if down {
            guard heldControl == nil else { return }
            heldControl = controlID
            released.remove(controlID)
            sendInput(controlID, pressed: true, revision: snapshot.revision)
        } else if let id = heldControl {
            heldControl = nil
            released.insert(id)
            sendInput(id, pressed: false, revision: snapshot.revision)
        }
    }

    private func sendInput(_ id: String, pressed: Bool, revision: UInt64) {
        sequence += 1
        peer?.send(.input(pressed: pressed, revision: revision, sequence: sequence,
                          designID: snapshot?.designID, controlID: id))
    }

    public func sendLive(_ message: LiveRequest, id: UUID) {
        guard connected, supportsLive, let peer, message.isValid else { return }
        switch message {
        case .start:
            guard liveCall == nil else { return }
            liveCall = id
        case .end:
            guard liveCall == id else { return }
            liveCall = nil
        case .frame:
            // Wait for a receipt from the Mac before sampling again. This bounds
            // the backlog even if the OS has room to buffer many stale frames.
            guard liveCall == id, frameInFlight == nil else { return }
            frameInFlight = id
        default:
            guard liveCall == id else { return }
        }
        peer.send(.liveRequest(id, message))
    }

    public func disconnect() {
        credential = nil
        sequence = 0
        paused = false
        resetTransport(ending: true)
        snapshot = nil
        error = nil
        status = "Disconnected"
    }

    public func suspend() {
        guard credential != nil else { return disconnect() }
        paused = true
        press(false)
        resetTransport()
        status = "Reconnecting"
    }

    public func resume() {
        guard paused, let credential else { return }
        paused = false
        deadline = .now + .seconds(60)
        discover(credential)
    }

    private func resetTransport(ending: Bool = false) {
        retry?.cancel()
        timeout?.cancel()
        browser?.cancel()
        browser = nil
        let old = peer
        peer = nil
        connected = false
        supportsLive = false
        supportsDesigns = false
        if let pending = designRequest { complete(pending.id, error: ProjectIssue("Your Mac disconnected.")) }
        frameInFlight = nil
        heldControl = nil
        released.removeAll()
        old?.close(ending: ending)
        // Audio is carried by a separate WebRTC peer. Tear it down immediately
        // even if the app is suspended before SwiftUI observes the disconnect.
        if let id = liveCall {
            liveCall = nil
            onLive?(id, .ended(paused ? nil : "Your Mac disconnected."))
        }
    }

    private func discover(_ ticket: Ticket) {
        status = ticket.expires == nil ? "Reconnecting" : "Looking for your Mac…"
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { self?.lost(ticket) }
        }
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let search = NWBrowser(for: .bonjour(type: Ticket.serviceType, domain: nil), using: parameters)
        browser = search
        search.browseResultsChangedHandler = { [weak self, weak search] results, _ in
            MainActor.assumeIsolated {
                guard let self, let search, self.browser === search else { return }
                for result in results {
                    if case let .service(name, _, _, _) = result.endpoint, name == ticket.id.uuidString {
                        self.connect(result.endpoint, ticket: ticket)
                        return
                    }
                }
            }
        }
        search.stateUpdateHandler = { [weak self, weak search] state in
            MainActor.assumeIsolated {
                guard let self, let search, self.browser === search else { return }
                switch state {
                case .failed: self.lost(ticket)
                case .waiting: self.status = "Waiting for local network access…"
                default: break
                }
            }
        }
        search.start(queue: .main)
    }

    private func lost(_ ticket: Ticket) {
        resetTransport()
        guard !paused else { return }
        if credential == nil && (deadline <= .now || (ticket.expires.map { $0 <= Date() } ?? false)) {
            disconnect()
            error = "Couldn’t connect. Allow Local Network access on both devices, check Wi-Fi and scan a new code."
            return
        }
        // Never discard an authenticated model because its Mac went to sleep.
        // The user can explicitly end the session, even while disconnected.
        if credential != nil { status = "Reconnecting" }
        let delay: Duration = deadline <= .now ? .seconds(5) : .seconds(1)
        retry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            self.discover(self.credential ?? ticket)
        }
    }

    private func connect(_ endpoint: NWEndpoint, ticket: Ticket) {
        browser?.cancel()
        browser = nil
        status = credential == nil ? "Authenticating…" : "Reconnecting"
        let link = Link(NWConnection(to: endpoint, using: ticket.parameters))
        peer = link
        link.onLoss = { [weak self, weak link] in
            guard let self, let link, self.peer === link else { return }
            if self.connected { self.deadline = .now + .seconds(60) }
            self.lost(self.credential ?? ticket)
        }
        link.onReceive = { [weak self, weak link] message in
            guard let self, let link, self.peer === link else { return }
            switch message {
            case let .session(session, live, designs):
                guard session.expires == nil, session.key.count == 32,
                      self.credential == nil || self.credential == session else { return link.close() }
                self.credential = session
                // Large initial previews may take longer than the discovery timeout.
                // Link monitors receive progress once the session is authenticated.
                self.timeout?.cancel()
                link.receivesProjects = true
                self.supportsLive = live == true
                self.supportsDesigns = designs == true
            case let .designResult(id, error):
                guard self.connected, self.supportsDesigns else { return link.close() }
                self.complete(id, error: error.map(ProjectIssue.init))
            case let .liveResponse(id, response):
                guard self.connected, self.supportsLive, response.isValid else { return link.close() }
                if case .ended = response, self.liveCall == id { self.liveCall = nil }
                self.onLive?(id, response)
            case let .frameReceived(id):
                guard self.connected, self.supportsLive, self.frameInFlight == id else { return link.close() }
                self.frameInFlight = nil
            case let .update(project, state, revision, metadata):
                let switchedDesign = self.snapshot?.designID != metadata?.id
                let newRevision = self.snapshot?.revision != revision
                guard self.credential != nil, let design = project ?? self.snapshot?.project,
                      project != nil || (!switchedDesign && self.snapshot?.revision == revision) else { return link.close() }
                if let project, (try? project.validate()) == nil { return link.close() }
                self.timeout?.cancel()
                if switchedDesign {
                    self.heldControl = nil
                    self.released.removeAll()
                }
                self.snapshot = Snapshot(project: design, state: state, revision: revision, designID: metadata?.id,
                                         isDesigning: metadata?.isDesigning ?? false, hasPreview: metadata?.hasPreview ?? true)
                self.connected = true
                self.status = "Connected"
                // A geometry revision can race an in-flight release. The Mac
                // rejects the old event. Reconcile only the released state,
                // never replay a press that could fire a toggle twice.
                if newRevision {
                    self.released.formIntersection(state.pressed)
                    for id in self.released { self.sendInput(id, pressed: false, revision: revision) }
                }
            case .heartbeat: break
            case .end: self.disconnect()
            default: link.close()
            }
        }
        link.start()
    }

    deinit { browser?.cancel() }
}
