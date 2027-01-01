import Foundation

/// Runs the far end of the WireGuard tunnel on 127.0.0.1 while GlassStore is open.
final class WireGuardReflector: @unchecked Sendable {
    static let shared = WireGuardReflector()

    // Guards everything below; the loop runs on its own thread.
    private let lock = NSLock()
    private var generation = 0
    private var running = false
    private var contact: Date?

    /// When the WireGuard app was last heard from.
    var lastContact: Date? { lock.withLock { contact } }
    var isRunning: Bool { lock.withLock { running } }

    func start(keys: WireGuardKeys, port: UInt16 = WireGuardKeys.port) throws {
        guard !isRunning else { return }
        let peer = try keys.peer()
        guard let socket = Self.open(port: port) else { throw WireGuardError.portInUse }
        let current = lock.withLock { () -> Int in
            generation += 1
            running = true
            return generation
        }
        let thread = Thread { [self] in run(current, peer, socket, port) }
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func run(_ current: Int, _ peer: WireGuardPeer, _ socket: Int32, _ port: UInt16) {
        var (peer, socket) = (peer, socket)
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while lock.withLock({ generation == current }) {
            var sender = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &sender) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(socket, &buffer, buffer.count, 0, $0, &length) }
            }
            if count < 0 {
                if [EAGAIN, EWOULDBLOCK, EINTR].contains(errno) { continue }
                // iOS takes the sockets of an app it suspended.
                close(socket)
                usleep(300_000)
                socket = Self.open(port: port) ?? -1
                continue
            }
            for answer in peer.receive(Data(buffer[..<count])) {
                answer.withUnsafeBytes { bytes in
                    withUnsafePointer(to: &sender) { pointer in
                        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            _ = sendto(socket, bytes.baseAddress, bytes.count, 0, $0, length)
                        }
                    }
                }
            }
            let heard = peer.lastContact
            lock.withLock { contact = heard }
        }
        close(socket)
    }

    func stop() {
        lock.withLock {
            generation += 1
            running = false
            contact = nil
        }
    }

    private static func open(port: UInt16) -> Int32? {
        let socket = LocalSocket.datagram()
        guard socket >= 0 else { return nil }
        var size: Int32 = 2 * 1024 * 1024
        setsockopt(socket, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        LocalSocket.setTimeout(socket, seconds: 1)
        guard LocalSocket.bind(socket, host: "127.0.0.1", port: port) else {
            close(socket)
            return nil
        }
        return socket
    }
}

/// The few socket calls the VPN code needs.
enum LocalSocket {
    static func datagram() -> Int32 {
        #if canImport(Darwin)
        socket(AF_INET, SOCK_DGRAM, 0)
        #else
        socket(AF_INET, Int32(SOCK_DGRAM.rawValue), 0)
        #endif
    }

    static func address(_ host: String, _ port: UInt16) -> sockaddr_in? {
        var address = sockaddr_in()
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        return inet_pton(AF_INET, host, &address.sin_addr) == 1 ? address : nil
    }

    static func setTimeout(_ socket: Int32, seconds: Int) {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    static func bind(_ socket: Int32, host: String, port: UInt16) -> Bool {
        guard var address = address(host, port) else { return false }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                #if canImport(Darwin)
                Darwin.bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                #else
                Glibc.bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                #endif
            }
        }
    }
}

/// Whether a VPN hands packets for the device address back to this iPhone: what is
/// sent there from a port has to arrive at that same port.
enum LoopbackProbe {
    static func check(host: String, attempts: Int = 4) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            let socket = LocalSocket.datagram()
            guard socket >= 0 else { return false }
            defer { close(socket) }
            LocalSocket.setTimeout(socket, seconds: 1)
            guard LocalSocket.bind(socket, host: "0.0.0.0", port: 0) else { return false }
            var own = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let named = withUnsafeMutablePointer(to: &own) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(socket, $0, &length) }
            }
            guard named == 0, var target = LocalSocket.address(host, UInt16(bigEndian: own.sin_port)) else { return false }
            let token = [UInt8](UUID().uuidString.utf8)
            var buffer = [UInt8](repeating: 0, count: 256)
            for _ in 0..<attempts {
                _ = withUnsafePointer(to: &target) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(socket, token, token.count, 0, $0, length) }
                }
                let count = recv(socket, &buffer, buffer.count, 0)
                if count == token.count, Array(buffer[..<count]) == token { return true }
                if count < 0, ![EAGAIN, EWOULDBLOCK, EINTR].contains(errno) { usleep(300_000) }
            }
            return false
        }.value
    }
}
