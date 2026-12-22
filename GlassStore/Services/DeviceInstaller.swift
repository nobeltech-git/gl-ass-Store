import Foundation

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
}

/// On-device installation is disabled in this build. The bundled idevice
/// library needs a newer iOS than this app supports, so these calls report
/// that installation is unavailable instead of linking the library.
actor DeviceInstaller {
    static let shared = DeviceInstaller()

    private static let unavailable = DeviceInstallError.setup(
        "On-device installation is not available in this build. Use the Install IPA button to sign and export the app instead.")

    func probe(pairing: Data, endpoint: DeviceEndpoint) async throws -> String {
        throw Self.unavailable
    }

    func install(ipa: URL, pairing: Data, endpoint: DeviceEndpoint, expectedUDID: String,
                 progress: @escaping @Sendable (Double) -> Void) async throws {
        throw Self.unavailable
    }
}
