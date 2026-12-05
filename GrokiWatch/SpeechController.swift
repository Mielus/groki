import AVFoundation

/// Speaks replies in Spanish (Spain). The synthesizer keeps its own system audio
/// session, so watchOS plays through connected AirPods / Bluetooth headphones
/// when there are any and through the watch speaker otherwise.
@MainActor
final class SpeechController: NSObject, AVSpeechSynthesizerDelegate {
    var onSpeakingChanged: (@MainActor (Bool) -> Void)?
    private let synthesizer = AVSpeechSynthesizer()
    private var currentUtterance: ObjectIdentifier?

    override init() {
        super.init()
        synthesizer.usesApplicationAudioSession = false
        synthesizer.delegate = self
    }

    static var isSpanishVoiceAvailable: Bool { AVSpeechSynthesisVoice(language: "es-ES") != nil }

    /// - Parameter rate: multiplier of the system default rate (see `GrokiSettings.speechRateRange`).
    @discardableResult
    func speak(_ text: String, rate: Double = 1) -> Bool {
        stop()
        guard let voice = AVSpeechSynthesisVoice(language: "es-ES") else { return false }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        let scaled = AVSpeechUtteranceDefaultSpeechRate * Float(rate)
        utterance.rate = min(max(scaled, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        currentUtterance = ObjectIdentifier(utterance)
        onSpeakingChanged?(true)
        synthesizer.speak(utterance)
        return true
    }

    func stop() {
        currentUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        onSpeakingChanged?(false)
    }

    private func finished(_ id: ObjectIdentifier) {
        guard currentUtterance == id else { return }
        currentUtterance = nil
        onSpeakingChanged?(false)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.finished(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.finished(id) }
    }
}
