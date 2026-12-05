import UserNotifications

/// Local delivery is possible only while watchOS still lets the app execute.
/// Reliable delivery after suspension requires a push sent by the backend.
actor ReplyNotifications {
    private let center = UNUserNotificationCenter.current()

    func requestPermission() async -> String {
        do {
            _ = try await center.requestAuthorization(options: [.alert])
            return await status()
        } catch {
            return "No se han podido activar los avisos. Prueba desde Ajustes del reloj."
        }
    }

    func status() async -> String {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return "Avisos sin sonido activados."
        case .denied:
            return "Permite las notificaciones de Groki en los ajustes del reloj."
        case .notDetermined:
            return "Los avisos están desactivados."
        @unknown default:
            return "Comprueba las notificaciones en los ajustes del reloj."
        }
    }

    func deliver(replyID: String) async {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = "Groki te ha contestado"
        // Keep the actual conversation private on the notification screen.
        content.body = "Abre Groki para leer la respuesta."
        content.threadIdentifier = "groki.replies"
        // Deliberately no sound, badge, credentials or conversation in userInfo.
        let request = UNNotificationRequest(
            identifier: "groki.reply.\(replyID)", content: content, trigger: nil
        )
        try? await center.add(request)
    }
}
