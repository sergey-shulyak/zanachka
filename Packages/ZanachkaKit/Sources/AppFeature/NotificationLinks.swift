import DesignSystem
import HomeWidgets
import MonthFeature
import UserNotifications

/// A tapped sync notice opens Month; the only other notifications are debt reminders, which open Upcoming.
public final class NotificationLinks: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = NotificationLinks()

    /// Call at launch, before the system hands over the tap that opened the app.
    @MainActor public static func install() {
        UNUserNotificationCenter.current().delegate = shared
    }

    public func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let link = response.notification.request.identifier == SyncNotice.identifier ? AppLink.month : AppLink.upcoming
        await MainActor.run { PendingActions.shared.link = link }
    }
}
