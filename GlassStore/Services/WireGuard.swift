import CryptoKit
import Foundation

// Written from the WireGuard paper (https://www.wireguard.com/papers/wireguard.pdf).
// "WireGuard" is a registered trademark of Jason A. Donenfeld.

/// BLAKE2s (RFC 7693), which WireGuard uses and CryptoKit does not have.
enum Blake2s {
    private static let iv: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    private static let sigma: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15], [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4], [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13], [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11], [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5], [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0]
    ]

    static func hash(_ parts: Data..., key: Data = Data(), length: Int = 32) -> Data {
        var h = iv
        h[0] ^= 0x01010000 ^ UInt32(key.count) << 8 ^ UInt32(length)
        var input = key.isEmpty ? [UInt8]() : [UInt8](key) + [UInt8](repeating: 0, count: 64 - key.count)
        parts.forEach { input.append(contentsOf: $0) }
        let size = input.count
        let blocks = max(1, (size + 63) / 64)
        input.append(contentsOf: [UInt8](repeating: 0, count: blocks * 64 - size))
        for block in 0..<blocks {
            let last = block == blocks - 1
            let message = (0..<16).map { word -> UInt32 in
                let at = block * 64 + word * 4
                return UInt32(input[at]) | UInt32(input[at + 1]) << 8 | UInt32(input[at + 2]) << 16 | UInt32(input[at + 3]) << 24
            }
            var v = h + iv
            v[12] ^= UInt32(truncatingIfNeeded: last ? size : (block + 1) * 64)
            if last { v[14] = ~v[14] }
            func mix(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt32, _ y: UInt32) {
                func rotate(_ value: UInt32, _ by: UInt32) -> UInt32 { value >> by | value << (32 - by) }
                v[a] = v[a] &+ v[b] &+ x; v[d] = rotate(v[d] ^ v[a], 16)
                v[c] = v[c] &+ v[d]; v[b] = rotate(v[b] ^ v[c], 12)
                v[a] = v[a] &+ v[b] &+ y; v[d] = rotate(v[d] ^ v[a], 8)
                v[c] = v[c] &+ v[d]; v[b] = rotate(v[b] ^ v[c], 7)
            }
            for s in sigma {
                mix(0, 4, 8, 12, message[s[0]], message[s[1]]); mix(1, 5, 9, 13, message[s[2]], message[s[3]])
                mix(2, 6, 10, 14, message[s[4]], message[s[5]]); mix(3, 7, 11, 15, message[s[6]], message[s[7]])
                mix(0, 5, 10, 15, message[s[8]], message[s[9]]); mix(1, 6, 11, 12, message[s[10]], message[s[11]])
                mix(2, 7, 8, 13, message[s[12]], message[s[13]]); mix(3, 4, 9, 14, message[s[14]], message[s[15]])
            }
            for i in 0..<8 { h[i] ^= v[i] ^ v[i + 8] }
        }
        return Data(h.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * UInt32($0))) } }.prefix(length))
    }

    static func hmac(key: Data, _ parts: Data...) -> Data {
        let key = [UInt8](key.count > 64 ? hash(key) : key)
        let padded = key + [UInt8](repeating: 0, count: 64 - key.count)
        let inner = hash(Data(padded.map { $0 ^ 0x36 }) + parts.reduce(Data(), +))
        return hash(Data(padded.map { $0 ^ 0x5c }), inner)
    }
}

/// The Noise IKpsk2 handshake state both sides keep.
private struct Handshake {
    private(set) var chain = Blake2s.hash(Data("Noise_IKpsk2_25519_ChaChaPoly_BLAKE2s".utf8))
    private(set) var transcript: Data

    init(responder: Data) {
        transcript = Blake2s.hash(chain, Data("WireGuard v1 zx2c4 Jason@zx2c4.com".utf8))
        mix(responder)
    }

    mutating func mix(_ data: Data) { transcript = Blake2s.hash(transcript, data) }

    /// Derives `count` keys; the first replaces the chaining key.
    mutating func derive(_ input: Data, count: Int) -> [Data] {
        let keys = Self.keys(chain, input, count)
        chain = keys[0]
        return keys
    }

    static func keys(_ chain: Data, _ input: Data, _ count: Int) -> [Data] {
        let secret = Blake2s.hmac(key: chain, input)
        return (1...count).reduce(into: []) { $0.append(Blake2s.hmac(key: secret, $0.last ?? Data(), Data([UInt8($1)]))) }
    }

    mutating func ephemeral(_ key: Data) { _ = derive(key, count: 1); mix(key) }

    mutating func seal(_ text: Data, secret: Data) throws -> Data {
        let sealed = try WireGuardPeer.seal(text, key: derive(secret, count: 2)[1], counter: 0, aad: transcript)
        mix(sealed)
        return sealed
    }

    mutating func open(_ sealed: Data, secret: Data) throws -> Data {
        let text = try WireGuardPeer.open(sealed, key: derive(secret, count: 2)[1], counter: 0, aad: transcript)
        mix(sealed)
        return text
    }

    /// The preshared-key step that ends the handshake; GlassStore uses none (all zeros).
    mutating func finish() -> Data {
        let keys = derive(Data(count: 32), count: 3)
        mix(keys[1])
        return keys[2]
    }
}

/// The far end of a WireGuard tunnel that hands every packet for the device address
/// straight back, which is how the app reaches this iPhone's own developer services.
/// It takes datagrams and returns the ones to send; sockets are someone else's job.
struct WireGuardPeer: @unchecked Sendable { // Only values and CryptoKit keys.
    static let deviceAddress = Data([10, 7, 0, 1])
    static let tunnelAddress = Data([10, 7, 1, 1])

    private struct Session {
        let sendKey: Data, receiveKey: Data
        let remoteIndex: Data
        let created: Date
        var sent: UInt64 = 0
        var highest: UInt64 = 0
        var seen: UInt64 = 0
    }

    private struct Pending { let index: Data; let ephemeral: Curve25519.KeyAgreement.PrivateKey; var state: Handshake }

    private let key: Curve25519.KeyAgreement.PrivateKey
    private let peer: Curve25519.KeyAgreement.PublicKey
    private var publicKey: Data { key.publicKey.rawRepresentation }
    private var sessions: [Data: Session] = [:]
    private var pending: Pending?
    private var lastTimestamp = Data()
    private var lastInitiation = Date.distantPast
    private(set) var lastContact: Date?

    init(key: Curve25519.KeyAgreement.PrivateKey, peer: Curve25519.KeyAgreement.PublicKey) {
        self.key = key
        self.peer = peer
    }

    /// The datagrams to answer `datagram` with. Anything not from the peer is ignored.
    mutating func receive(_ datagram: Data, now: Date = Date()) -> [Data] {
        let data = Data(datagram) // Indexes from zero.
        do {
            switch data.prefix(4) {
            case Data([1, 0, 0, 0]) where data.count == 148: return [try respond(to: data, now: now)]
            case Data([2, 0, 0, 0]) where data.count == 92: return [try complete(with: data, now: now)]
            case Data([4, 0, 0, 0]) where data.count >= 32: return try transport(data, now: now)
            default: return []
            }
        } catch { return [] }
    }

    // MARK: - Handshakes

    private func mac(_ message: Data, to key: Data) -> Data {
        Blake2s.hash(message, key: Blake2s.hash(Data("mac1----".utf8), key), length: 16)
    }

    private func shared(_ own: Curve25519.KeyAgreement.PrivateKey, _ other: Curve25519.KeyAgreement.PublicKey) throws -> Data {
        try own.sharedSecretFromKeyAgreement(with: other).withUnsafeBytes { Data($0) }
    }

    private static func newIndex() -> Data { Data((0..<4).map { _ in UInt8.random(in: .min ... .max) }) }

    private mutating func start(_ session: Session, index: Data, now: Date) {
        sessions = sessions.filter { now.timeIntervalSince($0.value.created) < 180 }
        sessions[index] = session
        lastContact = now
    }

    private mutating func respond(to data: Data, now: Date) throws -> Data {
        guard mac(data[..<116], to: publicKey) == data[116..<132] else { throw WireGuardError.refused }
        var state = Handshake(responder: publicKey)
        let theirs = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: data[8..<40])
        state.ephemeral(data[8..<40])
        let identity = try state.open(data[40..<88], secret: shared(key, theirs))
        guard identity == peer.rawRepresentation else { throw WireGuardError.refused }
        let timestamp = try state.open(data[88..<116], secret: shared(key, peer))
        // A repeated message would only restart the handshake, but it is not the peer's.
        guard lastTimestamp.lexicographicallyPrecedes(timestamp) else { throw WireGuardError.refused }
        lastTimestamp = timestamp

        let ours = Curve25519.KeyAgreement.PrivateKey()
        state.ephemeral(ours.publicKey.rawRepresentation)
        _ = state.derive(try shared(ours, theirs), count: 1)
        _ = state.derive(try shared(ours, peer), count: 1)
        let sealed = try Self.seal(Data(), key: state.finish(), counter: 0, aad: state.transcript)
        let index = Self.newIndex()
        var message = Data([2, 0, 0, 0]) + index + data[4..<8] + ours.publicKey.rawRepresentation + sealed
        message += mac(message, to: peer.rawRepresentation) + Data(count: 16)
        let keys = Handshake.keys(state.chain, Data(), 2)
        start(Session(sendKey: keys[1], receiveKey: keys[0], remoteIndex: data[4..<8], created: now), index: index, now: now)
        return message
    }

    /// Starts a handshake from this side. After GlassStore restarts, WireGuard still
    /// uses the old session and would only notice some 15 seconds later.
    mutating func initiate(now: Date = Date()) throws -> Data {
        lastInitiation = now
        var state = Handshake(responder: peer.rawRepresentation)
        let ours = Curve25519.KeyAgreement.PrivateKey()
        state.ephemeral(ours.publicKey.rawRepresentation)
        let identity = try state.seal(publicKey, secret: shared(ours, peer))
        // TAI64N: seconds and nanoseconds, big endian.
        let seconds = UInt64(0x400000000000000a) + UInt64(now.timeIntervalSince1970)
        let nanoseconds = UInt32(now.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) * 1e9)
        let time = withUnsafeBytes(of: seconds.bigEndian) { Data($0) } + withUnsafeBytes(of: nanoseconds.bigEndian) { Data($0) }
        let timestamp = try state.seal(time, secret: shared(key, peer))
        let index = Self.newIndex()
        var message = Data([1, 0, 0, 0]) + index + ours.publicKey.rawRepresentation + identity + timestamp
        message += mac(message, to: peer.rawRepresentation) + Data(count: 16)
        pending = Pending(index: index, ephemeral: ours, state: state)
        return message
    }

    private mutating func complete(with data: Data, now: Date) throws -> Data {
        guard let pending, pending.index == data[8..<12], mac(data[..<60], to: publicKey) == data[60..<76] else { throw WireGuardError.refused }
        var state = pending.state
        let theirs = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: data[12..<44])
        state.ephemeral(data[12..<44])
        _ = state.derive(try shared(pending.ephemeral, theirs), count: 1)
        _ = state.derive(try shared(key, theirs), count: 1)
        _ = try Self.open(data[44..<60], key: state.finish(), counter: 0, aad: state.transcript)
        self.pending = nil
        let keys = Handshake.keys(state.chain, Data(), 2)
        start(Session(sendKey: keys[0], receiveKey: keys[1], remoteIndex: data[4..<8], created: now), index: pending.index, now: now)
        // The peer only uses the session once it has received something on it.
        return try seal(Data(), session: pending.index)
    }

    // MARK: - Packets

    private mutating func transport(_ data: Data, now: Date) throws -> [Data] {
        let index = Data(data[4..<8])
        guard var session = sessions[index], now.timeIntervalSince(session.created) < 180 else {
            guard now.timeIntervalSince(lastInitiation) > 1 else { return [] }
            return [try initiate(now: now)]
        }
        let counter = data[8..<16].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        let packet = try Self.open(data[16...], key: session.receiveKey, counter: counter, aad: Data())
        // Each counter is taken once, within the last 64.
        let behind = session.highest &- counter
        if session.seen == 0 || counter > session.highest {
            let ahead = counter - session.highest
            session.seen = (session.seen == 0 || ahead > 63 ? 0 : session.seen << ahead) | 1
            session.highest = counter
        } else {
            guard behind < 64, session.seen & (1 << behind) == 0 else { return [] }
            session.seen |= 1 << behind
        }
        sessions[index] = session
        lastContact = now
        guard let reflected = Self.reflect(packet) else { return [] }
        return [try seal(reflected, session: index)]
    }

    private mutating func seal(_ packet: Data, session index: Data) throws -> Data {
        guard let session = sessions[index] else { throw WireGuardError.refused }
        // WireGuard pads to 16 bytes.
        let padded = packet + Data(count: (16 - packet.count % 16) % 16)
        let sealed = try Self.seal(padded, key: session.sendKey, counter: session.sent, aad: Data())
        let counter = withUnsafeBytes(of: session.sent.littleEndian) { Data($0) }
        sessions[index]?.sent += 1
        return Data([4, 0, 0, 0]) + session.remoteIndex + counter + sealed
    }

    /// The packet with its addresses swapped. Checksums are sums, so they stay valid.
    static func reflect(_ packet: Data) -> Data? {
        let packet = Data(packet)
        guard packet.count >= 20, packet[0] >> 4 == 4, packet[16..<20] == deviceAddress, packet[12..<16] == tunnelAddress else { return nil }
        let length = Int(packet[2]) << 8 | Int(packet[3])
        guard length >= 20, length <= packet.count else { return nil }
        return packet[..<12] + packet[16..<20] + packet[12..<16] + packet[20..<length]
    }

    // MARK: - Cipher

    private static func nonce(_ counter: UInt64) throws -> ChaChaPoly.Nonce {
        try ChaChaPoly.Nonce(data: Data(count: 4) + withUnsafeBytes(of: counter.littleEndian) { Data($0) })
    }

    fileprivate static func seal(_ text: Data, key: Data, counter: UInt64, aad: Data) throws -> Data {
        let box = try ChaChaPoly.seal(text, using: SymmetricKey(data: key), nonce: nonce(counter), authenticating: aad)
        return box.ciphertext + box.tag
    }

    fileprivate static func open(_ sealed: Data, key: Data, counter: UInt64, aad: Data) throws -> Data {
        guard sealed.count >= 16 else { throw WireGuardError.refused }
        let box = try ChaChaPoly.SealedBox(nonce: nonce(counter), ciphertext: sealed.dropLast(16), tag: sealed.suffix(16))
        return try ChaChaPoly.open(box, using: SymmetricKey(data: key), authenticating: aad)
    }
}

enum WireGuardError: LocalizedError {
    case refused, portInUse

    var errorDescription: String? {
        switch self {
        case .refused: "WireGuard sent something GlassStore did not expect."
        case .portInUse: "GlassStore could not open its WireGuard port. Close other apps that run a local VPN, such as SideStore, then try again."
        }
    }
}

/// Both ends' keys, made on this iPhone, and the file the WireGuard app imports.
struct WireGuardKeys: Codable, Sendable {
    static let port: UInt16 = 51820
    let server: Data
    let client: Data

    static func generate() -> WireGuardKeys {
        WireGuardKeys(server: Curve25519.KeyAgreement.PrivateKey().rawRepresentation,
                      client: Curve25519.KeyAgreement.PrivateKey().rawRepresentation)
    }

    func peer() throws -> WireGuardPeer {
        try WireGuardPeer(key: .init(rawRepresentation: server),
                          peer: Curve25519.KeyAgreement.PrivateKey(rawRepresentation: client).publicKey)
    }

    func configuration(port: UInt16 = port) throws -> String {
        let publicKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: server).publicKey.rawRepresentation
        return """
        [Interface]
        PrivateKey = \(client.base64EncodedString())
        Address = 10.7.1.1/32
        MTU = 1280

        [Peer]
        PublicKey = \(publicKey.base64EncodedString())
        AllowedIPs = 10.7.0.1/32
        Endpoint = 127.0.0.1:\(port)

        """
    }
}
