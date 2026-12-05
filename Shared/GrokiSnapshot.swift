import Foundation

/// What the watch-face complication shows. Written by the watch app into the
/// App Group shared with the widget extension; contains no credentials.
struct GrokiSnapshot: Codable, Sendable, Equatable {
    static let appGroup = "group.com.example.mimascota"
    private static let key = "grokiSnapshot"

    var mood: AssistantMood
    var text: String?
    var isWorking: Bool
    var pendingCount: Int
    var theme: GrokiTheme
    var updatedAt: Date

    static let placeholder = GrokiSnapshot(mood: .happy, text: nil, isWorking: false, pendingCount: 0,
                                           theme: .azul, updatedAt: Date(timeIntervalSince1970: 0))

    /// Without the App Group entitlement this falls back to private defaults and the
    /// complication simply shows the placeholder face.
    static var sharedDefaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static func load(from defaults: UserDefaults? = sharedDefaults) -> GrokiSnapshot {
        guard let data = defaults?.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(GrokiSnapshot.self, from: data) else { return .placeholder }
        return snapshot
    }

    func save(to defaults: UserDefaults? = GrokiSnapshot.sharedDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults?.set(data, forKey: Self.key)
    }
}
