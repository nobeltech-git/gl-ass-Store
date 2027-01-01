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

    /// When to remind about something that expires then: a day before, or nil when that is over.
    static func reminder(for expiry: Date, now: Date = Date()) -> Date? {
        let date = expiry.addingTimeInterval(-24 * 3600)
        return date > now.addingTimeInterval(60) ? date : nil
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
