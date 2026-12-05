import Foundation

enum VoiceError: String, Error, Codable, Sendable, LocalizedError {
    case microphoneDenied, noSpeech, recordingFailed, tooLarge
    case phoneUnavailable, permissionRequired, localRecognitionUnavailable
    case recognitionFailed, timedOut, busy, invalidReply

    var errorDescription: String? {
        switch self {
        case .microphoneDenied: "Activa el micrófono de Groki en los ajustes del reloj."
        case .noSpeech: "No he oído tu voz. Tócame y prueba otra vez."
        case .recordingFailed: "No he podido grabar. Tócame para intentarlo otra vez."
        case .tooLarge: "La grabación es demasiado larga. Prueba con una frase más corta."
        case .phoneUnavailable: "No llego a tu iPhone. Acércalo y comprueba Bluetooth y Wi-Fi."
        case .permissionRequired: "Abre Groki en el iPhone una vez y pulsa Activar voz del reloj."
        case .localRecognitionUnavailable: "La voz local en español no está disponible en tu iPhone. Puedes escribir o usar Dictado de Apple en Ajustes."
        case .recognitionFailed: "No he entendido la frase. Tócame y repítela."
        case .timedOut: "El iPhone no ha respondido a tiempo. No he enviado ninguna tarea."
        case .busy: "El iPhone sigue procesando otra frase. Prueba en unos segundos."
        case .invalidReply: "No he podido leer la transcripción. No se ha enviado nada."
        }
    }
}

struct VoicePacket: Codable, Sendable {
    static let maximumAudioBytes = 48 * 1024
    static let maximumPacketBytes = 60 * 1024
    let version: Int
    let id: UUID
    let audio: Data

    init(id: UUID, audio: Data) throws {
        guard !audio.isEmpty else { throw VoiceError.noSpeech }
        guard audio.count <= Self.maximumAudioBytes else { throw VoiceError.tooLarge }
        version = 1
        self.id = id
        self.audio = audio
    }

    func encoded() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumPacketBytes else { throw VoiceError.tooLarge }
        return data
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumPacketBytes else { throw VoiceError.tooLarge }
        let packet = try PropertyListDecoder().decode(Self.self, from: data)
        guard packet.version == 1 else { throw VoiceError.invalidReply }
        _ = try Self(id: packet.id, audio: packet.audio)
        return packet
    }
}

struct VoiceReply: Codable, Sendable {
    let id: UUID
    let text: String?
    let error: VoiceError?

    func validatedText(for expected: UUID) throws -> String {
        guard id == expected else { throw VoiceError.invalidReply }
        if let error { throw error }
        let clean = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw VoiceError.noSpeech }
        return String(clean.prefix(500))
    }
}

/// Conservative pause detection. No recording starts without a user's tap.
/// With `stopsOnPause == false` (press-and-hold) only releasing or the 20 s cap ends it.
struct VoiceActivityDetector: Sendable {
    enum Decision: Equatable { case keepRecording, finish, noSpeech }
    private(set) var heardVoice = false
    private var lastVoiceAt: TimeInterval = 0
    private var voicedSamples = 0
    var stopsOnPause = true

    init(stopsOnPause: Bool = true) { self.stopsOnPause = stopsOnPause }

    mutating func observe(decibels: Float, elapsed: TimeInterval) -> Decision {
        if decibels > -40 {
            voicedSamples += 1
            if voicedSamples >= 3 { heardVoice = true }
            lastVoiceAt = elapsed
        } else if !heardVoice {
            voicedSamples = 0
        }
        if elapsed >= 20 { return heardVoice ? .finish : .noSpeech }
        guard stopsOnPause else { return .keepRecording }
        if heardVoice, elapsed - lastVoiceAt >= 2.0 { return .finish }
        if !heardVoice, elapsed >= 6 { return .noSpeech }
        return .keepRecording
    }
}
