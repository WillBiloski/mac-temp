import AppKit
import UserNotifications

/// Tells you when your Mac starts overheating.
final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    var onClick: () -> Void = {}

    /// The first time, macOS asks whether Mac Temp may send notifications.
    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error { NSLog("Mac Temp: can't send alerts: %@", error.localizedDescription) }
        }
    }

    func send(busiest: String?) {
        let content = UNMutableNotificationContent()
        content.title = "Your Mac is overheating"
        content.body = (busiest.map { "\($0) is using the most CPU. " } ?? "") + "macOS is slowing your Mac to cool it."
        content.sound = .default
        // With the same identifier every time, a new alert replaces the last one instead of piling up.
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "overheating", content: content, trigger: nil))
    }

    func checkIfBlocked(_ done: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async { done(settings.authorizationStatus == .denied) }
        }
    }

    func openSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Without this, macOS shows nothing while the panel is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        DispatchQueue.main.async {
            self.onClick()
            done()
        }
    }
}
