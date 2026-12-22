import Foundation
import UIKit

/// Device identity.
///
/// The UDID is required to register the device with the developer portal. It is
/// not exposed by public API, so we read it from MobileGestalt — the same route
/// every sideloading tool uses. If the private symbol ever disappears we return
/// nil and the UI says "unavailable" instead of guessing.
enum DeviceInfo {
    static var udid: String? {
        mobileGestaltString("UniqueDeviceID")
    }

    static var productType: String? {
        mobileGestaltString("ProductType")
    }

    @MainActor
    static var name: String {
        UIDevice.current.name
    }

    @MainActor
    static var systemDescription: String {
        "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
    }

    private static func mobileGestaltString(_ key: String) -> String? {
        guard let handle = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_NOW) else { return nil }
        defer { dlclose(handle) }

        guard let symbol = dlsym(handle, "MGCopyAnswer") else { return nil }
        typealias CopyAnswer = @convention(c) (CFString) -> Unmanaged<CFString>?
        let copyAnswer = unsafeBitCast(symbol, to: CopyAnswer.self)

        guard let value = copyAnswer(key as CFString)?.takeRetainedValue() else { return nil }
        return value as String
    }
}
