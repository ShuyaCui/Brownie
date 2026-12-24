import BrownieCore
import Foundation
import UserNotifications

/// Manages macOS local notifications while strictly guarding every `UNUserNotificationCenter.current()`
/// call behind a `.app` bundle check so CLI execution (`swift run Brownie`) never crashes.
@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    var onOpenSession: ((String, Bool) -> Void)?

    private var didRequestAuthorization: Bool = false

    private var notificationCenter: UNUserNotificationCenter? {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return nil
        }
        return UNUserNotificationCenter.current()
    }

    override init() {
        super.init()
        if let center = notificationCenter {
            center.delegate = self
        }
    }

    func requestAuthorizationIfNeeded() {
        guard let center = notificationCenter, !didRequestAuthorization else { return }
        center.delegate = self
        didRequestAuthorization = true

        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            guard Bundle.main.bundleURL.pathExtension == "app" else { return }
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    func notifyWaiting(session: SessionRecord) {
        let content = UNMutableNotificationContent()
        content.title = "\(session.source.displayName) · 等审批"
        content.subtitle = session.title
        content.body = session.pendingCommand ?? "请回到窗口查看审批请求"
        content.sound = .default
        content.userInfo = [
            "sessionId": session.id,
            "action": "open"
        ]

        schedule(identifier: "brownie.waiting.\(session.id)", content: content)
    }

    func notifyDone(session: SessionRecord, minSeconds: Int) {
        let endDate = session.endedAt ?? session.lastEventAt
        let elapsed = max(0, endDate.timeIntervalSince(session.startedAt))
        guard elapsed >= TimeInterval(max(0, minSeconds)) else {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "\(session.source.displayName) · 已完工"
        content.subtitle = session.title
        if session.totalAdded > 0 || session.totalDeleted > 0 {
            content.body = "+\(session.totalAdded) -\(session.totalDeleted)"
        } else {
            content.body = "点击查看详情或赏只袜子 🧦"
        }
        content.sound = .default
        content.userInfo = [
            "sessionId": session.id,
            "action": "open"
        ]

        schedule(identifier: "brownie.done.\(session.id)", content: content)
    }

    func notifyError(session: SessionRecord) {
        let content = UNMutableNotificationContent()
        content.title = "\(session.source.displayName) · 出错"
        content.subtitle = session.title
        content.body = session.pendingCommand ?? "请回到窗口检查错误原因"
        content.sound = .default
        content.userInfo = [
            "sessionId": session.id,
            "action": "open"
        ]

        schedule(identifier: "brownie.error.\(session.id)", content: content)
    }

    func notifyReturnToPrevious(session: SessionRecord) {
        let content = UNMutableNotificationContent()
        content.title = "🔖 回到刚才"
        content.body = session.title
        content.sound = .default
        content.userInfo = [
            "sessionId": session.id,
            "action": "return"
        ]

        schedule(identifier: "brownie.return.\(session.id)", content: content)
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let sessionId = userInfo["sessionId"] as? String
        let isReturn = (userInfo["action"] as? String) == "return"

        if let sessionId, !sessionId.isEmpty {
            Task { @MainActor [weak self] in
                self?.onOpenSession?(sessionId, isReturn)
            }
        }
        completionHandler()
    }

    // MARK: - Helpers

    private func schedule(identifier: String, content: UNMutableNotificationContent) {
        guard let center = notificationCenter else { return }
        center.delegate = self
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: nil
        )
        center.add(request) { _ in }
    }
}
