import Foundation
import UserNotifications

/// Reminds the user a day before an app stops opening.
@MainActor
enum ExpiryReminder {
    static let key = "expiryReminders"

    /// Asks iOS for permission. False when the user does not allow notifications.
    static func allow() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Replaces all reminders by ones for these apps and GlassStore itself.
    static func plan(for apps: [InstalledAppRecord]) {
        let center = UNUserNotificationCenter.current()
        // Nothing else GlassStore sends waits for a date.
        center.removeAllPendingNotificationRequests()
        guard UserDefaults.standard.bool(forKey: key) else { return }
        var all = apps.map { (id: $0.id, name: $0.name, expiry: $0.expiresAt) }
        if let own = CurrentAppProfile.expiration { all.append((id: "GlassStore", name: "GlassStore", expiry: own)) }
        for item in all {
            guard let date = RefreshStatus.reminder(for: item.expiry) else { continue }
            let content = UNMutableNotificationContent()
            (content.title, content.body, content.sound) =
                ("\(item.name) expires tomorrow", "Open GlassStore and tap Refresh to keep it working.", .default)
            let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            center.add(UNNotificationRequest(identifier: "expiry " + item.id, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        }
    }
}
