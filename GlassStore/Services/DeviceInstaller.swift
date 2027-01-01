import Foundation
import IDevice

enum DeviceInstallError: LocalizedError {
    case setup(String)
    case native(String, Int32, String)

    var errorDescription: String? {
        switch self {
        case .setup(let text): text
        case .native(let stage, let code, let detail): "\(stage) failed (\(code)): \(detail)"
        }
    }
}

struct DeviceEndpoint: Sendable, Equatable {
    var host = "10.7.0.1"
    var port: UInt16 = 49152

    func socketAddress() throws -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard port > 0, inet_pton(AF_INET, host, &address.sin_addr) == 1 else {
            throw DeviceInstallError.setup("Enter a valid local VPN IPv4 address and port.")
        }
        // Pairing credentials may only be used on a local/private network.
        let value = UInt32(bigEndian: address.sin_addr.s_addr)
        guard value >> 24 == 10 || value >> 24 == 127 || value >> 16 == 0xC0A8
                || value >> 20 == 0xAC1 || value >> 16 == 0xA9FE else {
            throw DeviceInstallError.setup("The device connection must use a private or loopback IPv4 address.")
        }
        return address
    }
}

/// How the device's services are reached: through the remote pairing tunnel of iOS 17.4
/// and later, or directly with a lockdown pairing file before that.
private enum DeviceLink {
    case tunnel(OpaquePointer, OpaquePointer)
    case lockdown(OpaquePointer)
}

/// No await occurs while native handles are alive: idevice's AFC handles and
/// adapter must stay on the same thread for their complete lifetime.
actor DeviceInstaller {
    static let shared = DeviceInstaller()

    private nonisolated func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, stage: String) throws {
        guard let error else { return }
        let code = error.pointee.code
        let detail = error.pointee.message.map { String(cString: $0) } ?? "Device service rejected the operation"
        idevice_error_free(error)
        throw DeviceInstallError.native(stage, code, String(detail.prefix(250)))
    }

    private nonisolated func discard(_ error: UnsafeMutablePointer<IdeviceFfiError>?) {
        if let error { idevice_error_free(error) }
    }

    private nonisolated func withConnection<T>(pairing: Data, endpoint: DeviceEndpoint,
                                   _ action: (DeviceLink, String) throws -> T) throws -> T {
        if let udid = PairingStore.lockdownUDID(in: pairing) {
            guard !udid.isEmpty else { throw DeviceInstallError.setup("This pairing file does not name its iPhone. Make a new one.") }
            return try withLockdown(pairing: pairing, endpoint: endpoint) { try action($0, udid) }
        }
        var pairingHandle: OpaquePointer?
        try pairing.withUnsafeBytes { bytes in
            try check(rp_pairing_file_from_bytes(bytes.bindMemory(to: UInt8.self).baseAddress, UInt(pairing.count), &pairingHandle), stage: "Reading remote pairing")
        }
        guard let pairingHandle else { throw DeviceInstallError.setup("Import a valid remote pairing file.") }
        defer { rp_pairing_file_free(pairingHandle) }
        var address = try endpoint.socketAddress()
        var adapter: OpaquePointer?
        var handshake: OpaquePointer?
        idevice_set_global_timeout(20)
        let error = withUnsafePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: idevice_sockaddr.self, capacity: 1) {
                tunnel_create_rppairing($0, socklen_t(MemoryLayout<sockaddr_in>.size),
                    "GlassStore", pairingHandle, nil, nil, &adapter, &handshake)
            }
        }
        defer {
            if let handshake { rsd_handshake_free(handshake) }
            if let adapter {
                discard(adapter_close(adapter))
                adapter_free(adapter)
            }
        }
        try check(error, stage: "Connecting to this iPhone. Check that your VPN is on and pairing is done. This")
        guard let adapter, let handshake else { throw DeviceInstallError.setup("No device tunnel was established.") }
        var lockdown: OpaquePointer?
        try check(lockdownd_connect_rsd(adapter, handshake, &lockdown), stage: "Identifying device")
        guard let lockdown else { throw DeviceInstallError.setup("Device identity service is unavailable.") }
        defer { lockdownd_client_free(lockdown) }
        var value: UnsafeMutableRawPointer?
        try check(lockdownd_get_value(lockdown, "UniqueDeviceID", nil, &value), stage: "Reading device UDID")
        guard let value else { throw DeviceInstallError.setup("The device did not return its UDID.") }
        defer { plist_free(value) }
        var text: UnsafeMutablePointer<CChar>?
        plist_get_string_val(value, &text)
        guard let text else { throw DeviceInstallError.setup("The device returned an invalid UDID.") }
        defer { plist_mem_free(text) }
        let udid = String(cString: text)
        guard AppleSigningService.validUDID(udid) else { throw DeviceInstallError.setup("The connected device returned an invalid hardware UDID.") }
        var updated: UnsafeMutablePointer<UInt8>?
        var length: UInt = 0
        try check(rp_pairing_file_to_bytes(pairingHandle, &updated, &length), stage: "Saving remote pairing session")
        guard let updated else { throw DeviceInstallError.setup("No updated pairing session was returned.") }
        defer { idevice_data_free(updated, length) }
        try PairingStore.updateRemoteSession(Data(bytes: updated, count: Int(length)), original: pairing, deviceUDID: udid)
        return try action(.tunnel(adapter, handshake), udid)
    }

    private nonisolated func withLockdown<T>(pairing: Data, endpoint: DeviceEndpoint, _ action: (DeviceLink) throws -> T) throws -> T {
        idevice_set_global_timeout(20)
        let provider = try Self.lockdownProvider(pairing: pairing, endpoint: endpoint)
        defer { idevice_provider_free(provider) }
        let heartbeat = Heartbeat(pairing: pairing, endpoint: endpoint)
        defer { heartbeat.stop() }
        return try action(.lockdown(provider))
    }

    fileprivate static func lockdownProvider(pairing: Data, endpoint: DeviceEndpoint) throws -> OpaquePointer {
        func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?) throws {
            guard let error else { return }
            idevice_error_free(error)
            throw DeviceInstallError.setup("The pairing file or the VPN address cannot be used.")
        }
        var file: OpaquePointer?
        try pairing.withUnsafeBytes { bytes in
            try check(idevice_pairing_file_from_bytes(bytes.bindMemory(to: UInt8.self).baseAddress, UInt(pairing.count), &file))
        }
        var address = try DeviceEndpoint(host: endpoint.host, port: 62078).socketAddress()
        var provider: OpaquePointer?
        // Takes over the pairing file.
        try check(withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: idevice_sockaddr.self, capacity: 1) { idevice_tcp_provider_new($0, file, "GlassStore", &provider) }
        })
        guard let provider else { throw DeviceInstallError.setup("No device connection was established.") }
        return provider
    }

    private nonisolated func openFiles(_ link: DeviceLink) throws -> OpaquePointer {
        var client: OpaquePointer?
        let error = switch link {
        case .tunnel(let adapter, let handshake): afc_client_connect_rsd(adapter, handshake, &client)
        case .lockdown(let provider): afc_client_connect(provider, &client)
        }
        try check(error, stage: "Opening device file transfer")
        guard let client else { throw DeviceInstallError.setup("The device file-transfer service is unavailable.") }
        return client
    }

    private nonisolated func openInstaller(_ link: DeviceLink) throws -> OpaquePointer {
        var client: OpaquePointer?
        let error = switch link {
        case .tunnel(let adapter, let handshake): installation_proxy_connect_rsd(adapter, handshake, &client)
        case .lockdown(let provider): installation_proxy_connect(provider, &client)
        }
        try check(error, stage: "Opening device installer")
        guard let client else { throw DeviceInstallError.setup("The device installer is unavailable.") }
        return client
    }

    func probe(pairing: Data, endpoint: DeviceEndpoint) throws -> String {
        try withConnection(pairing: pairing, endpoint: endpoint) { link, udid in
            // Without a tunnel nothing has been asked of the device yet.
            if case .lockdown = link { installation_proxy_client_free(try openInstaller(link)) }
            return udid
        }
    }

    func install(ipa: URL, pairing: Data, endpoint: DeviceEndpoint, expectedUDID: String,
                 progress: @escaping @Sendable (Double) -> Void) throws {
        try withConnection(pairing: pairing, endpoint: endpoint) { link, udid in
            guard udid.caseInsensitiveCompare(expectedUDID) == .orderedSame else {
                throw DeviceInstallError.setup("The connected device does not match the device registered for signing.")
            }
            let afc = try openFiles(link)
            defer { afc_client_free(afc) }
            // A unique directory avoids touching another installer's files.
            let directory = "/PublicStaging/GlassStore-\(UUID().uuidString)"
            discard(afc_make_directory(afc, "/PublicStaging"))
            try check(afc_make_directory(afc, directory), stage: "Creating staging directory")
            defer { discard(afc_remove_path_and_contents(afc, directory)) }
            let remotePath = directory + "/app.ipa"
            var file: OpaquePointer?
            try check(afc_file_open(afc, remotePath, AfcWrOnly, &file), stage: "Opening staged IPA")
            guard let openedFile = file else { throw DeviceInstallError.setup("Could not stage this IPA on the device.") }
            defer { if let file { discard(afc_file_close(file)) } }
            let input = try FileHandle(forReadingFrom: ipa)
            defer { try? input.close() }
            let total = (try ipa.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
            var sent = 0
            while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                try Task.checkCancellation()
                try chunk.withUnsafeBytes { bytes in
                    try check(afc_file_write(openedFile, bytes.bindMemory(to: UInt8.self).baseAddress, chunk.count), stage: "Sending IPA")
                }
                sent += chunk.count
                progress(total > 0 ? 0.8 * Double(sent) / Double(total) : 0)
            }
            let closeError = afc_file_close(openedFile)
            file = nil // close consumes the handle, even when it reports an error.
            try check(closeError, stage: "Closing staged IPA")
            try Task.checkCancellation()
            let installer = try openInstaller(link)
            defer { installation_proxy_client_free(installer) }
            progress(0.85)
            try check(installation_proxy_install(installer, remotePath, nil), stage: "Installing signed app")
            progress(1)
        }
    }
}

/// iOS closes network connections to its services unless someone on the same network
/// answers its heartbeat. Only needed without a tunnel.
private final class Heartbeat: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var isStopped: Bool { lock.withLock { stopped } }

    init(pairing: Data, endpoint: DeviceEndpoint) {
        let thread = Thread { [self] in
            guard let provider = try? DeviceInstaller.lockdownProvider(pairing: pairing, endpoint: endpoint) else { return }
            defer { idevice_provider_free(provider) }
            var client: OpaquePointer?
            if let error = heartbeat_connect(provider, &client) { idevice_error_free(error) }
            guard let client else { return }
            defer { heartbeat_client_free(client) }
            var interval: UInt64 = 15
            while !isStopped {
                var next: UInt64 = 0
                let error = heartbeat_get_marco(client, interval, &next) ?? heartbeat_send_polo(client)
                if let error { idevice_error_free(error); return }
                interval = next + 5
            }
        }
        thread.start()
    }

    func stop() { lock.withLock { stopped = true } }
}
