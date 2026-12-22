import Foundation
import Darwin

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

/// On-device installation is disabled in this build. The bundled idevice
/// library needs a newer iOS than this app supports, so these calls report
/// that installation is unavailable instead of linking the library.
actor DeviceInstaller {
    static let shared = DeviceInstaller()

    private static var unavailable: DeviceInstallError {
        .setup(
        "On-device installation is not available in this build. Use the Install IPA button to sign and export the app instead.")
    }

    func probe(pairing: Data, endpoint: DeviceEndpoint) async throws -> String {
        throw Self.unavailable
    }

    func install(ipa: URL, pairing: Data, endpoint: DeviceEndpoint, expectedUDID: String,
                 progress: @escaping @Sendable (Double) -> Void) async throws {
        throw Self.unavailable
    }
}
