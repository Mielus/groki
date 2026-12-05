import SwiftUI
import UserNotifications

@main
struct MiMascotaApp: App {
    @StateObject private var configurationStore = ConfigurationStore()

    init() {
        // Al actualizar la antigua mascota, elimina sus avisos de cuidados pendientes.
        let oldIdentifiers = ["need.food", "need.happiness", "need.energy", "need.hygiene", "notification-test"]
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: oldIdentifiers)
        center.removeDeliveredNotifications(withIdentifiers: oldIdentifiers)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(configurationStore)
                .preferredColorScheme(.light)
        }
    }
}
