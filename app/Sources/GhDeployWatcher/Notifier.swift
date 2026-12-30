import AppKit
import UserNotifications
import WatcherCore

private let failureCategory = "deploy-failed"
private let openRunAction = "open-run"
private let urlKey = "url"

/// Opens a link that came from GitHub, only if it is a web address.
func openWebURL(_ text: String) {
    guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
          scheme == "https" || scheme == "http" else { return }
    NSWorkspace.shared.open(url)
}

protocol Notifying {
    func requestAuthorization()
    func deployFailed(_ n: FailureNotice)
    func rerunFailed(_ message: String)
}

/// Notifications through `UNUserNotificationCenter`; needs to run from a signed app bundle.
/// Create it at launch, so a tap that launches the app reaches the delegate.
final class UserNotifier: NSObject, Notifying, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
        let open = UNNotificationAction(identifier: openRunAction, title: "Open run", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: failureCategory, actions: [open], intentIdentifiers: []),
        ])
    }

    func requestAuthorization() {
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error { NSLog("notification permission: %@", error.localizedDescription) }
        }
    }

    func deployFailed(_ n: FailureNotice) {
        let content = UNMutableNotificationContent()
        content.title = "Deploy failed: \(n.label)"
        content.body = "\(n.repo) · \(runRef(n.run.title))"
        content.sound = .default
        content.categoryIdentifier = failureCategory
        content.userInfo = [urlKey: n.run.url]
        post(content, identifier: "\(n.key):\(n.run.notifyKey)")
    }

    func rerunFailed(_ message: String) {
        let content = UNMutableNotificationContent()
        content.title = "Re-run failed"
        content.body = message
        content.sound = .default
        post(content, identifier: UUID().uuidString)
    }

    private func post(_ content: UNNotificationContent, identifier: String) {
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) { error in
            if let error { NSLog("cannot send notification: %@", error.localizedDescription) }
        }
    }

    /// Without this, nothing is shown while the app is the active one.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let action = response.actionIdentifier
        let url = response.notification.request.content.userInfo[urlKey] as? String
        DispatchQueue.main.async {
            if let url, action == UNNotificationDefaultActionIdentifier || action == openRunAction {
                openWebURL(url)
            }
            done()
        }
    }
}
