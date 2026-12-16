import BetterRailAlarm
import BetterRailKit
import Synchronization
import UserNotifications

/// Runs for every visible push before it's shown, even when the app was force-quit.
/// Arrival-alarm pushes move the alarm here, since the app may not get to run before it rings.
final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    /// Handed over once, under the lock
    private struct Pending: @unchecked Sendable {
        let contentHandler: (UNNotificationContent) -> Void
        let content: UNMutableNotificationContent
        var failedBody: String?
    }

    private let pending = Mutex<Pending?>(nil)

    override func didReceive(
        _ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        let content =
            (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        let push = ArrivalAlarmPush(userInfo: request.content.userInfo)
        pending.withLock {
            $0 = Pending(contentHandler: contentHandler, content: content, failedBody: push?.failedBody)
        }

        guard let push else {
            deliver(failed: false)
            return
        }
        Task {
            let moved = await ArrivalAlarmScheduler.live.move(push)
            deliver(failed: !moved)
        }
    }

    override func serviceExtensionTimeWillExpire() {
        deliver(failed: true)
    }

    /// Hands the notification over once, whichever of the move or the timeout finishes first.
    private func deliver(failed: Bool) {
        guard let pending = pending.withLock({ pending in defer { pending = nil }; return pending }) else { return }
        if failed, let failedBody = pending.failedBody {
            pending.content.body = failedBody
        }
        pending.contentHandler(pending.content)
    }
}
