import DesignSystem
import HomeWidgets
import UserNotifications

/// A tapped notification opens Upcoming: the only ones the app sends are debt reminders.
public final class NotificationLinks: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = NotificationLinks()

    /// Call at launch, before the system hands over the tap that opened the app.
    @MainActor public static func install() {
        UNUserNotificationCenter.current().delegate = shared
    }

    public func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { PendingActions.shared.link = AppLink.upcoming }
    }
}
