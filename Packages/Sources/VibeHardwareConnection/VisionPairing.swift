import Combine
import CoreImage.CIFilterBuiltins
import CryptoKit
import Foundation
import Network

// The QR is a public reference image, never a bearer credential. Bind the
// existing TLS-PSK listener to this exchange only after an explicit comparison.
struct VisionExchange {
    static let service = "_vhvision._tcp"
    static let info = Data("VibeHardware Vision pairing v1".utf8)
    let ticket: Ticket
    let comparison: String
    let request: Data

    private init(request: Data, export: (Data, Int) throws -> SymmetricKey) throws {
        self.request = request
        func bytes(_ label: String, _ count: Int) throws -> [UInt8] {
            try export(Data(label.utf8), count).withUnsafeBytes { Array($0) }
        }
        let b = try bytes("listener", 16)
        let id = UUID(uuid: (b[0],b[1],b[2],b[3],b[4],b[5],b[6],b[7],b[8],b[9],b[10],b[11],b[12],b[13],b[14],b[15]))
        ticket = Ticket(id: id, key: Data(try bytes("tls-psk", 32)), expires: Date().addingTimeInterval(120))
        comparison = try bytes("compare", 5).map { String(format: "%02X", $0) }.joined()
    }

    init(publicKey: Data) throws {
        let key = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)
        let sender = try HPKE.Sender(recipientKey: key, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: Self.info)
        try self.init(request: sender.encapsulatedKey) { try sender.exportSecret(context: $0, outputByteCount: $1) }
    }

    init(key: Curve25519.KeyAgreement.PrivateKey, request: Data) throws {
        let receiver = try HPKE.Recipient(privateKey: key, ciphersuite: .Curve25519_SHA256_ChachaPoly,
                                          info: Self.info, encapsulatedKey: request)
        try self.init(request: request) { try receiver.exportSecret(context: $0, outputByteCount: $1) }
    }
}

public enum VisionMarker {
    /// Eye and marker positions relative to the movable frame (metres).
    /// Project through the opening so the frame can sit in front of the display.
    public static func aligned(eye: SIMD3<Float>, marker: SIMD3<Float>) -> Bool {
        let ray = marker - eye
        guard eye.z > 0, ray.z < -0.001 else { return false }
        let intersection = eye - ray * (eye.z / ray.z)
        return abs(intersection.x) < 0.085 && abs(intersection.y) < 0.085
    }

    public static func image(_ name: String) -> CGImage? {
        guard Data(base64Encoded: name)?.count == 32 else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(("VHV1:" + name).utf8)
        filter.correctionLevel = "H"
        guard let qr = filter.outputImage?.transformed(by: .init(scaleX: 12, y: 12)) else { return nil }
        return CIContext().createCGImage(qr, from: qr.extent)
    }
}

@MainActor
public final class VisionInvitation: ObservableObject {
    @Published public private(set) var marker: String?
    @Published public private(set) var comparison: String?
    @Published public private(set) var error: String?
    private var listener: NWListener?
    private var exchange: VisionExchange?
    private var incoming: NWConnection?
    private var expiry: Task<Void, Never>?
    public init() {}

    public func start() {
        stop()
        error = nil
        let key = Curve25519.KeyAgreement.PrivateKey()
        let name = key.publicKey.rawRepresentation.base64EncodedString()
        do {
            let server = try NWListener(using: .tcp)
            listener = server
            server.service = .init(name: name, type: VisionExchange.service)
            server.stateUpdateHandler = { [weak self, weak server] state in
                MainActor.assumeIsolated {
                    guard let self, let server, self.listener === server else { return }
                    switch state {
                    case .ready: self.marker = name
                    case .failed(let error): self.stop(); self.error = error.localizedDescription
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self, weak server] connection in
                MainActor.assumeIsolated {
                    guard let self, let server, self.listener === server, self.incoming == nil,
                          self.exchange == nil else { connection.cancel(); return }
                    self.receive(connection, key: key)
                }
            }
            server.start(queue: .main)
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(120))
                guard !Task.isCancelled else { return }
                self?.stop()
                self?.error = "Pairing expired. Generate a new marker."
            }
        } catch { self.error = error.localizedDescription }
    }

    private func receive(_ connection: NWConnection, key: Curve25519.KeyAgreement.PrivateKey) {
        incoming = connection
        connection.start(queue: .main)
        let timeout = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { connection.cancel() }
        }
        connection.receive(minimumIncompleteLength: 32, maximumLength: 32) { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                timeout.cancel()
                connection.cancel()
                guard let self, self.incoming === connection else { return }
                self.incoming = nil
                guard error == nil, let data, data.count == 32,
                      let exchange = try? VisionExchange(key: key, request: data) else { return }
                self.exchange = exchange
                self.comparison = exchange.comparison
                self.listener?.cancel()
                self.listener = nil
            }
        }
    }

    public func approve(on host: HardwareHost) {
        guard let exchange, !host.hasSession else { return }
        stop()
        host.start(exchange.ticket, vision: true)
    }

    public func stop() {
        expiry?.cancel()
        listener?.cancel()
        listener = nil
        incoming?.cancel()
        incoming = nil
        exchange = nil
        comparison = nil
        marker = nil
    }
}

@MainActor
public final class VisionDiscovery {
    private let browser = NWBrowser(for: .bonjour(type: VisionExchange.service, domain: nil), using: .tcp)
    private var endpoints: [String: NWEndpoint] = [:]
    private var connection: NWConnection?
    public init() {}

    public func browse(_ update: @escaping ([String]) -> Void, failure: @escaping (String) -> Void) {
        browser.stateUpdateHandler = { state in
            MainActor.assumeIsolated {
                if case .failed(let error) = state { failure(error.localizedDescription) }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.endpoints.removeAll()
                for item in results {
                    if case .service(let name, _, _, _) = item.endpoint,
                       Data(base64Encoded: name)?.count == 32 { self.endpoints[name] = item.endpoint }
                }
                update(Array(self.endpoints.keys.sorted().prefix(8)))
            }
        }
        browser.start(queue: .main)
    }

    public func match(_ name: String, completion: @escaping (String, String) -> Void, failure: @escaping () -> Void) {
        guard let endpoint = endpoints[name], let key = Data(base64Encoded: name),
              let exchange = try? VisionExchange(publicKey: key), let payload = exchange.ticket.payload else {
            failure()
            return
        }
        let link = NWConnection(to: endpoint, using: .tcp)
        connection = link
        link.start(queue: .main)
        link.send(content: exchange.request, completion: .contentProcessed { [weak self] error in
            MainActor.assumeIsolated {
                guard let self, self.connection === link else { return }
                link.cancel()
                self.connection = nil
                if error == nil { completion(exchange.comparison, payload) } else { failure() }
            }
        })
    }

    public func stop() {
        browser.cancel()
        connection?.cancel()
        connection = nil
    }
}
