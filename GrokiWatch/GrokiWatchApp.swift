import SwiftUI

@main
struct GrokiWatchApp: App {
    @StateObject private var configuration = ConfigurationStore()
    @StateObject private var assistant = WatchAssistant()

    var body: some Scene {
        WindowGroup {
            GrokiWatchView()
                .environmentObject(configuration)
                .environmentObject(assistant)
                .environment(\.locale, Locale(identifier: "es_ES"))
                .preferredColorScheme(.dark)
        }
    }
}
