import AppIntents
import Combine
import Foundation

enum LaunchRequest: Equatable, Sendable {
    case talk
    case send(String)
    case history
    case shortcuts
}

/// Carries a request from Siri, the Action button, a complication tap or a
/// `groki://` link to the home screen, which acts once the app is active.
@MainActor
final class LaunchRouter: ObservableObject {
    static let shared = LaunchRouter()
    @Published var pending: LaunchRequest?

    /// groki://talk, groki://history, groki://shortcuts
    func handle(_ url: URL) {
        guard url.scheme?.lowercased() == "groki" else { return }
        switch url.host?.lowercased() {
        case "history", "historial": pending = .history
        case "shortcuts", "atajos": pending = .shortcuts
        default: pending = .talk
        }
    }
}

struct TalkToGrokiIntent: AppIntent {
    static var title: LocalizedStringResource { "Habla con Groki" }
    static var description: IntentDescription { IntentDescription("Abre Groki y empieza a escucharte.") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        LaunchRouter.shared.pending = .talk
        return .result()
    }
}

struct AskGrokiIntent: AppIntent {
    static var title: LocalizedStringResource { "Pregunta a Groki" }
    static var description: IntentDescription { IntentDescription("Envía un mensaje a Groki.") }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Mensaje")
    var message: String

    @MainActor
    func perform() async throws -> some IntentResult {
        LaunchRouter.shared.pending = .send(message)
        return .result()
    }
}

struct GrokiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TalkToGrokiIntent(),
            phrases: [
                "Habla con \(.applicationName)",
                "Hablar con \(.applicationName)",
                "Oye \(.applicationName)"
            ],
            shortTitle: "Habla con Groki",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: AskGrokiIntent(),
            phrases: ["Pregunta a \(.applicationName)"],
            shortTitle: "Pregunta a Groki",
            systemImageName: "text.bubble"
        )
    }
}
