import Foundation
import UserNotifications

/// The local notification for a sync that ended while the app was away; it names no amount, person or bank.
public enum SyncNotice: Sendable, Equatable {
    case finished
    case stopped

    public static let identifier = "sync-finished"

    /// nil when the user is looking at the app or has not allowed notifications.
    public static func choose(success: Bool, inBackground: Bool, status: UNAuthorizationStatus) -> SyncNotice? {
        guard inBackground, [.authorized, .provisional].contains(status) else { return nil }
        return success ? .finished : .stopped
    }

    var title: String {
        switch self {
        case .finished: String(localized: "sync.notice.finished.title", bundle: .module)
        case .stopped: String(localized: "sync.notice.stopped.title", bundle: .module)
        }
    }

    var body: String {
        switch self {
        case .finished: String(localized: "sync.notice.finished.body", bundle: .module)
        case .stopped: String(localized: "sync.notice.stopped.body", bundle: .module)
        }
    }

    /// Asked once, when the first sync starts, so the prompt appears before the user leaves.
    public static func requestPermission() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    /// One notice at a time: a new one replaces the last.
    public static func post(success: Bool, inBackground: Bool) async {
        let center = UNUserNotificationCenter.current()
        guard let notice = choose(success: success, inBackground: inBackground, status: await center.notificationSettings().authorizationStatus) else { return }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }

    /// A new sync makes the last notice stale.
    public static func clear() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    }
}
