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
                                   _ action: (OpaquePointer, OpaquePointer, String) throws -> T) throws -> T {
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
        try check(error, stage: "Connecting to device; enable LocalDevVPN and check pairing")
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
        return try action(adapter, handshake, udid)
    }

    func probe(pairing: Data, endpoint: DeviceEndpoint) throws -> String {
        try withConnection(pairing: pairing, endpoint: endpoint) { _, _, udid in udid }
    }

    func install(ipa: URL, pairing: Data, endpoint: DeviceEndpoint, expectedUDID: String,
                 progress: @escaping @Sendable (Double) -> Void) throws {
        try withConnection(pairing: pairing, endpoint: endpoint) { adapter, handshake, udid in
            guard udid.caseInsensitiveCompare(expectedUDID) == .orderedSame else {
                throw DeviceInstallError.setup("The connected device does not match the device registered for signing.")
            }
            var afc: OpaquePointer?
            try check(afc_client_connect_rsd(adapter, handshake, &afc), stage: "Opening device file transfer")
            guard let afc else { throw DeviceInstallError.setup("The device file-transfer service is unavailable.") }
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
            var installer: OpaquePointer?
            try check(installation_proxy_connect_rsd(adapter, handshake, &installer), stage: "Opening device installer")
            guard let installer else { throw DeviceInstallError.setup("The device installer is unavailable.") }
            defer { installation_proxy_client_free(installer) }
            progress(0.85)
            try check(installation_proxy_install(installer, remotePath, nil), stage: "Installing signed app")
            progress(1)
        }
    }

    /// Every app on the device that a provisioning profile keeps running, with the
    /// date it stops opening. App Store apps have no profile and are left out.
    func sideloadedApps(pairing: Data, endpoint: DeviceEndpoint) throws -> [SideloadedApp] {
        try withConnection(pairing: pairing, endpoint: endpoint) { adapter, handshake, _ -> [SideloadedApp] in
            let profiles = try installedProfiles(adapter, handshake)
            var client: OpaquePointer?
            try check(installation_proxy_connect_rsd(adapter, handshake, &client), stage: "Opening app list")
            guard let client else { throw DeviceInstallError.setup("The device's app list is unavailable.") }
            defer { installation_proxy_client_free(client) }
            var result: UnsafeMutableRawPointer?
            var count = 0
            try check(installation_proxy_get_apps(client, "User", nil, 0, &result, &count), stage: "Reading installed apps")
            guard let result, count > 0 else { return [] }
            let apps = result.bindMemory(to: plist_t?.self, capacity: count)
            defer { idevice_plist_array_free(apps, UInt(count)) }
            return (0..<count).compactMap { index -> SideloadedApp? in
                guard let app = apps[index], let bundleID = text(app, "CFBundleIdentifier"),
                      let entitlements = plist_dict_get_item(app, "Entitlements"),
                      let applicationID = text(entitlements, "application-identifier"),
                      let expiresAt = SideloadedApp.expiry(applicationID: applicationID, profiles: profiles) else { return nil }
                return SideloadedApp(bundleID: bundleID,
                    name: text(app, "CFBundleDisplayName") ?? text(app, "CFBundleName") ?? bundleID,
                    version: text(app, "CFBundleShortVersionString") ?? "", expiresAt: expiresAt)
            }
        }
    }

    private nonisolated func installedProfiles(_ adapter: OpaquePointer, _ handshake: OpaquePointer) throws -> [SideloadedApp.Profile] {
        var client: OpaquePointer?
        try check(misagent_connect_rsd(adapter, handshake, &client), stage: "Opening profile list")
        guard let client else { throw DeviceInstallError.setup("The device's profile list is unavailable.") }
        defer { misagent_client_free(client) }
        var profiles: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?
        var lengths: UnsafeMutablePointer<Int>?
        var count = 0
        try check(misagent_copy_all(client, &profiles, &lengths, &count), stage: "Reading profiles")
        guard let profiles, let lengths else { return [] }
        defer { misagent_free_profiles(profiles, lengths, count) }
        return (0..<count).compactMap { index in
            profiles[index].flatMap { SideloadedApp.profile(from: Data(bytes: $0, count: lengths[index])) }
        }
    }

    private nonisolated func text(_ dictionary: plist_t, _ key: String) -> String? {
        // libplist owns the item; only the copied string is ours to free.
        guard let item = plist_dict_get_item(dictionary, key) else { return nil }
        var value: UnsafeMutablePointer<CChar>?
        plist_get_string_val(item, &value)
        guard let value else { return nil }
        defer { plist_mem_free(value) }
        return String(cString: value)
    }
}
