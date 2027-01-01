import Foundation
import XCTest
@testable import GlassStore

final class WireGuardTests: XCTestCase {
    func testBlake2sVectors() {
        func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
        // RFC 7693 appendix B, and the keyed vector of the BLAKE2 reference code.
        XCTAssertEqual(hex(Blake2s.hash(Data("abc".utf8))), "508c5e8c327c14e2e1a72ba34eeb452f37458b209ed63a294d999b4c86675982")
        XCTAssertEqual(hex(Blake2s.hash(Data(), key: Data(0..<32))), "48a8997da407876b3d79c0d92325ad3b89cbb754d86ab71aee047ad345fd2c49")
    }

    private func packet(_ payload: String) -> Data {
        let body = Data(payload.utf8)
        return Data([0x45, 0, 0, UInt8(20 + body.count), 0, 0, 0, 0, 64, 17, 0, 0]) + WireGuardPeer.tunnelAddress + WireGuardPeer.deviceAddress + body
    }

    func testReflectSwapsAddressesAndIgnoresOtherTraffic() throws {
        let sent = packet("hello")
        let back = try XCTUnwrap(WireGuardPeer.reflect(sent + Data(count: 7)))
        XCTAssertEqual(back, sent[..<12] + WireGuardPeer.deviceAddress + WireGuardPeer.tunnelAddress + Data("hello".utf8))
        var other = sent
        other[16] = 8
        XCTAssertNil(WireGuardPeer.reflect(other))
        XCTAssertNil(WireGuardPeer.reflect(Data([0x45])))
    }

    func testHandshakeCompletesAndStrangersAreIgnored() throws {
        let keys = WireGuardKeys.generate()
        var server = try keys.peer()
        var client = try WireGuardPeer(key: .init(rawRepresentation: keys.client), peer: .init(rawRepresentation:
            XCTUnwrap(Data(base64Encoded: XCTUnwrap(keys.configuration().split(separator: "\n").first { $0.hasPrefix("PublicKey") }).dropFirst(12).description))))
        let hello = try client.initiate()
        let response = try XCTUnwrap(server.receive(hello).first)
        XCTAssertEqual(response.count, 92)
        XCTAssertEqual(client.receive(response).count, 1, "the keepalive that confirms the session")
        XCTAssertTrue(server.receive(hello).isEmpty, "the same message again")
        var stranger = try WireGuardKeys.generate().peer()
        XCTAssertTrue(server.receive(try stranger.initiate()).isEmpty)
        XCTAssertTrue(server.receive(Data("garbage".utf8)).isEmpty)
    }

    func testUnknownSessionStartsANewHandshake() throws {
        var server = try WireGuardKeys.generate().peer()
        XCTAssertEqual(server.receive(Data([4, 0, 0, 0]) + Data(count: 40)).first?.count, 148)
        XCTAssertTrue(server.receive(Data([4, 0, 0, 0]) + Data(count: 40)).isEmpty, "not for every packet")
    }
}
