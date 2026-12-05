import SwiftUI

@main
struct GrokiWatchApp: App {
    @StateObject private var configuration = ConfigurationStore()
    @StateObject private var assistant = WatchAssistant()
    @StateObject private var router = LaunchRouter.shared

    var body: some Scene {
        WindowGroup {
            GrokiWatchView()
                .environmentObject(configuration)
                .environmentObject(assistant)
                .environmentObject(router)
                .environment(\.locale, Locale(identifier: "es_ES"))
                .preferredColorScheme(.dark)
                .onOpenURL { router.handle($0) }
        }
    }
}
