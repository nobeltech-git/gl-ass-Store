import AVFoundation
import dnssd
import Foundation
import IDevice
import UIKit
import UserNotifications

// How a phone pairs with an app on itself, and what iOS needs for it, was worked out
// by BariStore (docs/pairing.md, MIT License); the handshake is the idevice library's.

/// Pairs this iPhone with GlassStore without a pairing file: GlassStore announces
/// itself, and Settings › Privacy & Security › Developer Mode lists
/// "Pair with GlassStore". Settings can do that since iOS 27.
@MainActor
final class LocalPairing: ObservableObject {
    enum Phase: Equatable {
        case idle
        case waiting
        case code(String)
        case wrongCode
        case paired
        case failed(String)
    }

    @Published private(set) var phase = Phase.idle
    private var session: PairingSession?
    private let awake = KeepAwake()
    private var background = UIBackgroundTaskIdentifier.invalid

    nonisolated static var isSupported: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 }

    var isRunning: Bool { session != nil }

    /// `onPaired` gets the pairing file and, when Settings tells it, this iPhone's UDID.
    func start(onPaired: @escaping @MainActor (Data) throws -> Void) async {
        guard session == nil else { return }
        // The code has to be seen over Settings.
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        guard session == nil else { return }
        phase = .waiting
        let session = PairingSession { [weak self] event in
            Task { @MainActor in self?.handle(event, onPaired: onPaired) }
        }
        self.session = session
        awake.start()
        background = UIApplication.shared.beginBackgroundTask { [weak self] in
            Task { @MainActor in self?.endBackgroundTask() }
        }
        session.start()
    }

    func stop() {
        finish()
        phase = .idle
    }

    private func handle(_ event: PairingSession.Event, onPaired: @MainActor (Data) throws -> Void) {
        guard session != nil else { return }
        switch event {
        case .code(let code):
            phase = .code(code)
            notify("Pairing code: \(code)", "Type this code in Settings to pair with GlassStore.")
        case .wrongCode:
            phase = .wrongCode
            notify("That code did not match", "Tap “Pair with GlassStore” again to get a new one.")
        case .paired(let file):
            do {
                try onPaired(file)
                phase = .paired
                notify("Paired", "Go back to GlassStore to continue.")
            } catch { phase = .failed(error.localizedDescription) }
            finish()
        case .failed(let reason):
            phase = .failed(reason)
            finish()
        }
    }

    private func finish() {
        session?.cancel()
        session = nil
        awake.stop()
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.sound) = (title, body, .default)
        // One identifier: a new message takes the place of the last.
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "pairing", content: content, trigger: nil))
    }
}

/// One announcement and the connections it brings, on a thread of its own.
private final class PairingSession: @unchecked Sendable {
    enum Event: Sendable {
        case code(String), wrongCode, paired(Data), failed(String)
    }

    private static let attempts = 3
    private static let timeout: TimeInterval = 10 * 60
    private static let service = "_remotepairing-pairable-host._tcp"

    private let onEvent: @Sendable (Event) -> Void
    private let lock = NSLock()
    private var cancelled = false
    private var connection: Int32 = -1

    init(onEvent: @escaping @Sendable (Event) -> Void) { self.onEvent = onEvent }

    func start() {
        let thread = Thread { [self] in
            do { onEvent(.paired(try run())) }
            catch is CancellationError {}
            catch { onEvent(.failed(error.localizedDescription)) }
        }
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    func cancel() {
        lock.withLock {
            cancelled = true
            // Ends a handshake the library is waiting in.
            if connection >= 0 { shutdown(connection, SHUT_RDWR) }
        }
    }

    private var isCancelled: Bool { lock.withLock { cancelled } }

    private func run() throws -> Data {
        // A new identity every time: Settings does not list one it already knows.
        var host: OpaquePointer?
        var identifier: UnsafeMutablePointer<CChar>?
        var records: UnsafeMutablePointer<UInt8>?
        var length: UInt = 0
        try check(pairable_host_prepare("GlassStore", nil, false, &host, &identifier, &records, &length, nil))
        defer { pairable_host_free(host) }
        guard let host, let identifier, let records else { throw DeviceInstallError.setup("Pairing could not be prepared.") }
        defer { idevice_string_free(identifier); idevice_data_free(records, length) }
        let text = try PropertyListSerialization.propertyList(from: Data(bytes: records, count: Int(length)), format: nil) as? [String: String] ?? [:]

        let (listener, port) = try listen()
        defer { close(listener) }
        let announcement = try Announcement(name: String(cString: identifier), type: Self.service, port: port, text: text)
        defer { announcement.stop() }

        var wrong = 0
        let deadline = Date().addingTimeInterval(Self.timeout)
        while true {
            if isCancelled { throw CancellationError() }
            if let problem = announcement.problem { throw DeviceInstallError.setup(problem) }
            guard Date() < deadline else { throw DeviceInstallError.setup("Settings did not connect within 10 minutes. Start pairing again.") }
            var wait = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&wait, 1, 500) > 0 else { continue }
            let socket = accept(listener, nil, nil)
            guard socket >= 0 else {
                // iOS takes the sockets of an app it suspended.
                throw DeviceInstallError.setup("iOS paused GlassStore while it was pairing. Start pairing again.")
            }
            lock.withLock { connection = socket }
            defer {
                lock.withLock { connection = -1 }
                close(socket)
            }
            let relay = CodeRelay(onEvent)
            var file: OpaquePointer?
            let error = pairable_host_accept_fd(host, socket, { code, context in
                guard let code, let context else { return }
                Unmanaged<CodeRelay>.fromOpaque(context).takeUnretainedValue().send(String(cString: code))
            }, Unmanaged.passUnretained(relay).toOpaque(), nil, &file)
            if isCancelled {
                if let error { idevice_error_free(error) }
                if let file { rp_pairing_file_free(file) }
                throw CancellationError()
            }
            if let error {
                // Something else on the network may look at the port: only a try that
                // got as far as a code counts.
                guard relay.sent else { idevice_error_free(error); continue }
                wrong += 1
                if wrong >= Self.attempts { try check(error) }
                idevice_error_free(error)
                onEvent(.wrongCode)
                continue
            }
            guard let file else { throw DeviceInstallError.setup("Pairing returned no pairing file.") }
            defer { rp_pairing_file_free(file) }
            var bytes: UnsafeMutablePointer<UInt8>?
            var size: UInt = 0
            try check(rp_pairing_file_to_bytes(file, &bytes, &size))
            guard let bytes else { throw DeviceInstallError.setup("The pairing file is empty.") }
            defer { idevice_data_free(bytes, size) }
            return Data(bytes: bytes, count: Int(size))
        }
    }

    private func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?) throws {
        guard let error else { return }
        defer { idevice_error_free(error) }
        let detail = error.pointee.message.map { String(cString: $0) } ?? "the device refused"
        throw DeviceInstallError.setup("Pairing failed: \(detail.prefix(200))")
    }

    /// A TCP listener for IPv4 and IPv6 on a free port.
    private func listen() throws -> (Int32, UInt16) {
        let listener = socket(AF_INET6, SOCK_STREAM, 0)
        var off: Int32 = 0
        setsockopt(listener, IPPROTO_IPV6, IPV6_V6ONLY, &off, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_addr = in6addr_any
        var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
        let ready = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, length) == 0 && Darwin.listen(listener, 4) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        guard listener >= 0, ready else {
            if listener >= 0 { close(listener) }
            throw DeviceInstallError.setup("GlassStore could not open a port for pairing.")
        }
        return (listener, UInt16(bigEndian: address.sin6_port))
    }

    /// Carries the code out of the library's callback.
    private final class CodeRelay {
        private let onEvent: @Sendable (Event) -> Void
        private(set) var sent = false
        init(_ onEvent: @escaping @Sendable (Event) -> Void) { self.onEvent = onEvent }
        func send(_ code: String) {
            sent = true
            onEvent(.code(code))
        }
    }
}

/// A Bonjour service, published until it is stopped.
private final class Announcement: @unchecked Sendable {
    private var service: DNSServiceRef?
    private let queue = DispatchQueue(label: "GlassStore.pairing.bonjour")
    private let lock = NSLock()
    private var failure: DNSServiceErrorType = 0

    init(name: String, type: String, port: UInt16, text: [String: String]) throws {
        var record = Data()
        for (key, value) in text.sorted(by: { $0.key < $1.key }) {
            let entry = Data("\(key)=\(value)".utf8).prefix(255)
            record.append(UInt8(entry.count))
            record.append(entry)
        }
        let error = record.withUnsafeBytes { bytes in
            DNSServiceRegister(&service, 0, 0, name, type, nil, nil, port.bigEndian, UInt16(bytes.count), bytes.baseAddress,
                { _, _, error, _, _, _, context in
                    guard let context else { return }
                    Unmanaged<Announcement>.fromOpaque(context).takeUnretainedValue().report(error)
                }, Unmanaged.passUnretained(self).toOpaque())
        }
        guard error == 0, let service else { throw DeviceInstallError.setup(Self.explain(error)) }
        DNSServiceSetDispatchQueue(service, queue)
    }

    var problem: String? {
        let error = lock.withLock { failure }
        return error == 0 ? nil : Self.explain(error)
    }

    private func report(_ error: DNSServiceErrorType) { lock.withLock { failure = error } }

    /// Nothing calls back once this returns.
    func stop() {
        queue.sync {
            if let service { DNSServiceRefDeallocate(service) }
            service = nil
        }
    }

    private static func explain(_ error: DNSServiceErrorType) -> String {
        // NoAuth and PolicyDenied.
        [-65555, -65570].contains(Int(error))
            ? "GlassStore may not use the local network. Turn it on in Settings → Privacy & Security → Local Network, then start pairing again."
            : "GlassStore could not announce itself to Settings (\(error)). Join Wi-Fi, then start pairing again."
    }
}

/// Plays silence, mixed with whatever else plays, so that iOS keeps GlassStore running
/// while the user is in Settings. Only on during pairing.
@MainActor
private final class KeepAwake {
    private var player: AVAudioPlayer?

    func start() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: .mixWithOthers)
        try? session.setActive(true)
        player = try? AVAudioPlayer(data: Self.silence)
        player?.numberOfLoops = -1
        player?.play()
    }

    func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// One second of 8 kHz, 16-bit mono silence as a WAV file.
    private static var silence: Data {
        func little<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let size: UInt32 = 16_000
        var file = Data("RIFF".utf8)
        file += little(size + 36)
        file += Data("WAVEfmt ".utf8)
        file += little(16 as UInt32)
        // PCM, one channel, rate, bytes a second, bytes a sample, bits a sample.
        for value: UInt16 in [1, 1] { file += little(value) }
        for value: UInt32 in [8_000, 16_000] { file += little(value) }
        for value: UInt16 in [2, 16] { file += little(value) }
        file += Data("data".utf8)
        file += little(size)
        file += Data(count: Int(size))
        return file
    }
}
