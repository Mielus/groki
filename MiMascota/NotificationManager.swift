import Foundation
import UserNotifications

@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    func requestPermission() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func update(for snapshot: Pet) async throws {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional else { return }
        let pending = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        var pet = snapshot
        pet.advance(to: Date())

        for need in Need.allCases {
            let id = "need.\(need.rawValue)"
            let seconds = pet.secondsUntilLow(need)
            if seconds > 0 {
                center.removePendingNotificationRequests(withIdentifiers: [id])
                center.removeDeliveredNotifications(withIdentifiers: [id])
            } else if pending.contains(where: { $0.identifier == id })
                        || delivered.contains(where: { $0.request.identifier == id }) {
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = "\(pet.name) te necesita"
            content.body = "\(need.title) está al 20 % o menos. ¡Ven a cuidarme!"
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: max(5, seconds), repeats: false
            )
            try await center.add(UNNotificationRequest(
                identifier: id, content: content, trigger: trigger
            ))
        }
    }

    #if DEBUG
    func sendTest() async throws {
        let content = UNMutableNotificationContent()
        content.title = "¡Los avisos funcionan!"
        content.body = "Tu mascota podrá avisarte cuando necesite cuidados."
        content.sound = .default
        try await center.add(UNNotificationRequest(
            identifier: "notification-test", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        ))
    }
    #endif

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }
}
