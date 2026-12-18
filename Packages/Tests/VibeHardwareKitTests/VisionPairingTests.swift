import CryptoKit
import Foundation
import Testing
@testable import VibeHardwareConnection

struct VisionPairingTests {
    @Test func voiceAndReviewWithoutARSharing() throws {
        let requests: [LiveRequest] = [.start(offer: "v=0", revision: 42), .connected,
                                       .decide(proposal: UUID(), apply: true), .end]
        for request in requests {
            let data = try JSONEncoder().encode(request)
            let decoded = try JSONDecoder().decode(LiveRequest.self, from: data)
            #expect(decoded == request)
            #expect(decoded.isAllowed(vision: true))
        }
        #expect(!LiveRequest.start(offer: "", revision: 42).isAllowed(vision: true))
        let frame = LiveRequest.frame(jpeg: Data([0xff, 0xd8, 0xff, 0xd9]), revision: 42)
        for request in [frame, .sharing(true)] {
            #expect(!request.isAllowed(vision: true))
            #expect(request.isAllowed(vision: false))
        }
    }

    @Test func markerMustBeVisibleThroughTheFrame() {
        let eye: SIMD3<Float> = [0,0,0.4]
        #expect(VisionMarker.aligned(eye: eye, marker: [0,0,-0.25]))
        #expect(VisionMarker.aligned(eye: eye, marker: [0.15,0,-0.4]))
        #expect(!VisionMarker.aligned(eye: eye, marker: [0.2,0,-0.4]))
        #expect(!VisionMarker.aligned(eye: eye, marker: [0,0.2,-0.3]))
        #expect(!VisionMarker.aligned(eye: eye, marker: [0,0,0.6]))
    }

    @Test func publicMarkerNeverContainsThePairingSecret() throws {
        let key = Curve25519.KeyAgreement.PrivateKey()
        let data = key.publicKey.rawRepresentation
        let name = data.base64EncodedString()
        #expect(VisionMarker.image(name) != nil)
        #expect(VisionMarker.image("invalid") == nil)
        #expect(Ticket(payload: name) == nil)
        let headset = try VisionExchange(publicKey: data)
        let mac = try VisionExchange(key: key, request: headset.request)
        #expect(mac.ticket.id == headset.ticket.id)
        #expect(mac.ticket.key == headset.ticket.key)
        #expect(mac.ticket.key != data)
        #expect(mac.comparison == headset.comparison)
        #expect(mac.comparison.count == 10)
        let other = try VisionExchange(publicKey: data)
        #expect(other.ticket.id != mac.ticket.id)
        #expect(other.comparison != mac.comparison)
        #expect(throws: (any Error).self) { try VisionExchange(key: key, request: Data()) }
    }
}
