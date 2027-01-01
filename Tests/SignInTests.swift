import Foundation
import XCTest
@testable import GlassStore

final class SignInTests: XCTestCase {
    private func identity(serial: String) -> AnisetteIdentity {
        AnisetteIdentity(server: "https://example.invalid", clientInfo: "info", userAgent: "agent",
                         keychainID: Data(0..<16), adiPB: Data([1]), serial: serial)
    }

    func testEveryIdentityGetsASerialNumberOfItsOwn() {
        let serials = (0..<50).map { _ in AnisetteClient.newSerial() }
        XCTAssertEqual(Set(serials).count, 50)
        XCTAssertTrue(serials.allSatisfy { $0.range(of: "^[0-9CDFGHJKLMNPQRTVWXY]{10}$", options: .regularExpression) != nil })
    }

    func testOnlyTheSharedSerialNumberIsReplaced() {
        let shared = identity(serial: AnisetteClient.sharedSerial)
        let renewed = shared.withOwnSerial
        XCTAssertNotEqual(renewed.serial, shared.serial)
        XCTAssertEqual(renewed.deviceID, shared.deviceID)
        XCTAssertEqual(renewed.adiPB, shared.adiPB)
        XCTAssertEqual(identity(serial: "ABC").withOwnSerial.serial, "ABC")
        XCTAssertEqual(identity(serial: "").withOwnSerial.serial, "")
    }

    func testSignInRequestDescribesTheDeviceAndTheApp() {
        let anisette = AnisetteData(headers: ["X-Mme-Device-Id": "D", "X-Apple-I-MD": "O", "X-Apple-I-MD-M": "M",
            "X-Apple-I-MD-RINFO": "17106176", "X-Apple-I-SRL-NO": "S", "X-Apple-I-MD-LU": "L"])
        let data = AppleAuthService.clientDictionary(anisette, now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(data, ["bootstrap": "true", "icscrec": "true", "loc": "en_US", "pbe": "false", "prkgen": "true", "svct": "iCloud",
            "X-Apple-I-Client-Time": "1970-01-01T00:00:00Z", "X-Apple-I-TimeZone": "UTC", "X-Apple-Locale": "en_US",
            "X-Apple-I-MD-LU": "L", "X-Apple-I-SRL-NO": "S", "X-Apple-I-MD": "O", "X-Apple-I-MD-M": "M", "X-Mme-Device-Id": "D",
            "cbid": "com.illia.glassstore", "capp": "GlassStore"])
    }

    func testARefusalOfEveryoneIsRetriedButAWrongAddressIsNot() {
        XCTAssertTrue(AppleAuthService.mayTryAnother(after: AppleAuthError.requestRefused))
        XCTAssertFalse(AppleAuthService.mayTryAnother(after: AppleAuthError.unknownAccount))
        XCTAssertFalse(AppleAuthService.mayTryAnother(after: AppleAuthError.badCredentials("")))
    }
}
