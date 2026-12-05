import Foundation
import UserNotifications

/// Posts a macOS notification when a check newly fails. Does nothing when running outside an
/// app bundle (e.g. the `--snapshot` debug mode), where UNUserNotificationCenter would crash.
@MainActor
final class Notifier {
    private var authorized: Bool?

    private var available: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    func post(id: String, title: String, body: String) {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        // Same identifier replaces an earlier notification for the same check.
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        Task {
            if authorized == nil {
                authorized = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            }
            if authorized == true { try? await center.add(request) }
        }
    }
}
