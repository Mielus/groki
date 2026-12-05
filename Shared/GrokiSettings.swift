import Foundation

enum GrokiTheme: String, Codable, Sendable, CaseIterable, Identifiable {
    case azul, turquesa, verde, morado, naranja, rosa

    var id: String { rawValue }

    var name: String {
        switch self {
        case .azul: "Azul"
        case .turquesa: "Turquesa"
        case .verde: "Verde"
        case .morado: "Morado"
        case .naranja: "Naranja"
        case .rosa: "Rosa"
        }
    }

    /// Main screen colour of the character; lighter and darker tones derive from it.
    var rgb: (red: Double, green: Double, blue: Double) {
        switch self {
        case .azul: (0.02, 0.61, 0.96)
        case .turquesa: (0.00, 0.72, 0.72)
        case .verde: (0.18, 0.74, 0.33)
        case .morado: (0.55, 0.36, 0.96)
        case .naranja: (0.98, 0.52, 0.10)
        case .rosa: (0.96, 0.33, 0.62)
        }
    }

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = GrokiTheme(rawValue: value) ?? .azul
    }
}

struct QuickPrompt: Codable, Sendable, Identifiable, Equatable, Hashable {
    var id: UUID
    var text: String

    init(id: UUID = UUID(), text: String) {
        self.id = id
        self.text = text
    }

    /// "Recuérdame…" ends with an ellipsis: Groki listens and sends the prefix plus what you say.
    var expectsMore: Bool { text.hasSuffix("…") || text.hasSuffix("...") }

    var prefix: String {
        var value = text
        while value.hasSuffix(".") || value.hasSuffix("…") { value.removeLast() }
        return value.trimmingCharacters(in: .whitespaces)
    }

    func message(completing spoken: String) -> String {
        guard expectsMore else { return text }
        let rest = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rest.isEmpty else { return prefix }
        return prefix + " " + rest
    }
}

/// Preferences only: nothing here is secret. Synced phone <-> watch with
/// WatchConnectivity application context; the newest `updatedAt` wins.
struct GrokiSettings: Codable, Sendable, Equatable {
    static let speechRateRange: ClosedRange<Double> = 0.6...1.4
    static let maximumShortcuts = 12

    var voiceEnabled: Bool
    /// Multiplier of the system default speech rate.
    var speechRate: Double
    /// true: releasing the button sends at once. false: show the text and confirm.
    var walkieTalkie: Bool
    var hapticsEnabled: Bool
    var theme: GrokiTheme
    var showReplyOnWatchFace: Bool
    var shortcuts: [QuickPrompt]
    var updatedAt: Date

    static let defaultShortcuts: [QuickPrompt] = [
        QuickPrompt(text: "¿Qué tengo hoy?"),
        QuickPrompt(text: "Cartelera de hoy"),
        QuickPrompt(text: "Recuérdame…"),
        QuickPrompt(text: "¿Qué tiempo hará hoy?"),
        QuickPrompt(text: "Resume mis correos importantes")
    ]

    static let `default` = GrokiSettings(
        voiceEnabled: true, speechRate: 1.0, walkieTalkie: true, hapticsEnabled: true,
        theme: .azul, showReplyOnWatchFace: true, shortcuts: defaultShortcuts,
        updatedAt: Date(timeIntervalSince1970: 0)
    )

    init(voiceEnabled: Bool, speechRate: Double, walkieTalkie: Bool, hapticsEnabled: Bool,
         theme: GrokiTheme, showReplyOnWatchFace: Bool, shortcuts: [QuickPrompt], updatedAt: Date) {
        self.voiceEnabled = voiceEnabled
        self.speechRate = speechRate
        self.walkieTalkie = walkieTalkie
        self.hapticsEnabled = hapticsEnabled
        self.theme = theme
        self.showReplyOnWatchFace = showReplyOnWatchFace
        self.shortcuts = shortcuts
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case voiceEnabled, speechRate, walkieTalkie, hapticsEnabled, theme
        case showReplyOnWatchFace, shortcuts, updatedAt
    }

    /// Missing keys fall back to defaults so older or newer builds can exchange settings.
    init(from decoder: any Decoder) throws {
        let fallback = GrokiSettings.default
        let values = try decoder.container(keyedBy: CodingKeys.self)
        voiceEnabled = try values.decodeIfPresent(Bool.self, forKey: .voiceEnabled) ?? fallback.voiceEnabled
        speechRate = try values.decodeIfPresent(Double.self, forKey: .speechRate) ?? fallback.speechRate
        walkieTalkie = try values.decodeIfPresent(Bool.self, forKey: .walkieTalkie) ?? fallback.walkieTalkie
        hapticsEnabled = try values.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? fallback.hapticsEnabled
        theme = try values.decodeIfPresent(GrokiTheme.self, forKey: .theme) ?? fallback.theme
        showReplyOnWatchFace = try values.decodeIfPresent(Bool.self, forKey: .showReplyOnWatchFace)
            ?? fallback.showReplyOnWatchFace
        shortcuts = try values.decodeIfPresent([QuickPrompt].self, forKey: .shortcuts) ?? fallback.shortcuts
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt) ?? fallback.updatedAt
        self = normalized()
    }

    func normalized() -> GrokiSettings {
        var copy = self
        copy.speechRate = min(max(speechRate, Self.speechRateRange.lowerBound), Self.speechRateRange.upperBound)
        copy.shortcuts = Array(shortcuts
            .map { QuickPrompt(id: $0.id, text: String($0.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))) }
            .filter { !$0.text.isEmpty }
            .prefix(Self.maximumShortcuts))
        return copy
    }

    /// Equal apart from `updatedAt`.
    func hasSameContent(as other: GrokiSettings) -> Bool {
        var mine = self
        mine.updatedAt = other.updatedAt
        return mine == other
    }

    static func load(from data: Data?) -> GrokiSettings {
        guard let data, let saved = try? JSONDecoder().decode(GrokiSettings.self, from: data) else { return .default }
        return saved
    }

    func encoded() -> Data? { try? JSONEncoder().encode(self) }
}
