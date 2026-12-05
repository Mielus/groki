import Foundation

/// Los valores los introduce la persona en el iPhone; no hay credenciales predeterminadas.
struct AssistantConfiguration: Codable, Sendable, Equatable {
    let webhookURL: URL
    let key: String
    let channel: String

    init(webhookURL: URL, key: String, channel: String) {
        self.webhookURL = webhookURL
        self.key = key
        self.channel = channel
    }

    static func validated(webhookURL: String, key: String, channel: String) throws -> Self {
        let address = webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let topic = channel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address) else { throw ConfigurationError.invalidURL }
        let configuration = Self(webhookURL: url, key: key, channel: topic)
        try configuration.validate()
        return configuration
    }

    func validate() throws {
        guard let components = URLComponents(url: webhookURL, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.fragment == nil,
              !webhookURL.absoluteString.contains(where: { $0.isWhitespace })
        else { throw ConfigurationError.invalidURL }

        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !key.contains(where: { $0.isNewline }),
              !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { throw ConfigurationError.invalidKey }

        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
        guard !channel.isEmpty, channel.count <= 200,
              channel.unicodeScalars.allSatisfy({ allowed.contains($0) })
        else { throw ConfigurationError.invalidChannel }
    }
}

enum ConfigurationError: LocalizedError {
    case invalidURL, invalidKey, invalidChannel

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "Escribe una URL HTTPS válida, sin usuario, contraseña ni fragmento."
        case .invalidKey:
            "Escribe la clave en una sola línea, sin saltos de línea."
        case .invalidChannel:
            "Escribe solo el nombre del canal: letras, números, guiones o guiones bajos."
        }
    }
}
