import Foundation

/// How long a signed app still opens, in the words the screens show.
struct RefreshStatus: Equatable, Sendable {
    enum Level: Int, Comparable, Sendable {
        case expired, urgent, soon, fresh
        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let level: Level
    /// "3 days 4 hours left"
    let remaining: String
    /// What is left of the signature's life, 0...1.
    let fraction: Double

    init(expiresAt: Date, signedAt: Date? = nil, now: Date = Date()) {
        let left = expiresAt.timeIntervalSince(now)
        switch left {
        case ...0: level = .expired
        case ..<(24 * 3600): level = .urgent
        case ..<(3 * 24 * 3600): level = .soon
        default: level = .fresh
        }
        // A free Apple ID signs for seven days; a paid one for a year.
        let total = max(signedAt.map { expiresAt.timeIntervalSince($0) } ?? 0, 7 * 24 * 3600)
        fraction = min(max(left / total, 0), 1)
        remaining = left <= 0 ? "Expired \(Self.duration(-left)) ago" : "\(Self.duration(left)) left"
    }

    static func duration(_ interval: TimeInterval) -> String {
        let minutes = Int(interval / 60)
        let (days, hours) = (minutes / 1440, minutes % 1440 / 60)
        func unit(_ value: Int, _ name: String) -> String { "\(value) \(name)\(value == 1 ? "" : "s")" }
        if days >= 14 { return unit(days, "day") }
        if days > 0 { return hours > 0 ? "\(unit(days, "day")) \(unit(hours, "hour"))" : unit(days, "day") }
        if hours > 0 { return minutes % 60 > 0 ? "\(unit(hours, "hour")) \(minutes % 60) min" : unit(hours, "hour") }
        return minutes > 0 ? "\(minutes) min" : "less than a minute"
    }
}

/// An app on this iPhone that is signed with a profile, whichever tool installed it.
struct SideloadedApp: Codable, Identifiable, Sendable, Equatable {
    let bundleID: String
    let name: String
    let version: String
    let expiresAt: Date

    var id: String { bundleID }

    struct Profile: Sendable {
        let applicationID: String
        let expiresAt: Date
    }

    /// iOS opens an app as long as any profile on the device covers it.
    static func expiry(applicationID: String, profiles: [Profile]) -> Date? {
        let exact = profiles.filter { $0.applicationID == applicationID }
        let matches = exact.isEmpty
            ? profiles.filter { $0.applicationID.hasSuffix("*") && applicationID.hasPrefix($0.applicationID.dropLast()) }
            : exact
        return matches.map(\.expiresAt).max()
    }

    static func profile(from data: Data) -> Profile? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = (try? PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil)) as? [String: Any],
              let applicationID = (plist["Entitlements"] as? [String: Any])?["application-identifier"] as? String,
              let expiresAt = plist["ExpirationDate"] as? Date else { return nil }
        return Profile(applicationID: applicationID, expiresAt: expiresAt)
    }
}
