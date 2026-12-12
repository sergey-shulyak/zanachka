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

    // The completion-handler variant: the async one resumed UIKit's snapshot work off the main thread and aborted.
    public func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let link = response.notification.request.identifier == SyncNotice.identifier ? AppLink.month : AppLink.upcoming
        nonisolated(unsafe) let done = completionHandler
        Task { @MainActor in
            PendingActions.shared.link = link
            done()
        }
    }
}
