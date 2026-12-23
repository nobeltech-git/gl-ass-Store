import Foundation
import ZIPFoundation

actor AppSnapshot {
    static let shared = AppSnapshot()

    func makeIPA(bundle: URL) throws -> URL {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("GlassStore-self-\(UUID().uuidString)")
        do {
            let payload = directory.appendingPathComponent("Payload")
            try fm.createDirectory(at: payload, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            try fm.copyItem(at: bundle, to: payload.appendingPathComponent(bundle.lastPathComponent))
            let ipa = directory.appendingPathComponent("original.ipa")
            try fm.zipItem(at: payload, to: ipa)
            return ipa
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }
}

enum CurrentAppProfile {
    static var expiration: Date? {
        guard let data = try? Data(contentsOf: Bundle.main.bundleURL.appendingPathComponent("embedded.mobileprovision")),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let profile = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any] else { return nil }
        return profile["ExpirationDate"] as? Date
    }
}
